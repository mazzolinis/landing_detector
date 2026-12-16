// [landing_detector] Remote network (pipeline P of the landing detector app): instead of running the
// network on the phone, each analysed frame is JPEG-encoded and sent over TCP to a PC server
// (landing_detector/server/landing_server.py), which runs a larger network and sends back the detections.
// Each answer is converted to the same YOLOResult the local Segmenter produces, so the streaming to
// Dart and the app logic do not change.
//
// Protocol (all integers big-endian, as DataOutputStream/DataInputStream and Python struct ">"):
//   phone → PC, one message per frame:
//     "LDF1" | u32 header length | u32 JPEG length | header (JSON, UTF-8) | JPEG bytes
//     header: {"id": frame number, "t": capture timestamp ns (CameraX), "rot": degrees to rotate the
//              JPEG clockwise to make it upright, "masks": [class names whose masks are wanted]}
//   PC → phone, exactly one answer per frame, in the same order:
//     "LDR1" | u32 header length | u32 mask bytes length | header (JSON) | mask bytes
//     header: {"id", "skipped": bool, "w", "h": mask grid, "ms": {"dec", "net", "post"} server times,
//              "det": [[class name, conf, x1, y1, x2, y2 (normalized to the upright frame), mask index or -1]]}
//     mask bytes: the masks one after the other, each w*h bits row by row, packed 8 per byte, most
//     significant bit first (numpy.packbits), every mask padded to a whole byte.
//
// Flow: sending and receiving are separate, on two threads.
//   - Camera analysis thread (YOLOView.onFrame): readyToSend() says whether a frame can go now; if
//     not, the frame is dropped at once (the thread never waits: CameraX then delivers a fresh frame).
//     A frame goes only with fewer than MAX_IN_FLIGHT frames waiting for an answer ("slots", like a
//     counting semaphore with try_acquire). The rest-rhythm timer stays in YOLOView
//     (shouldRunInference): it slows down the sending, not the answers.
//   - Receiver thread (one per connection): blocked on the socket; every answer frees its slot and goes
//     to onAnswer at once (YOLOView streams it to Dart). Answers are never held back waiting for the
//     next frame.
// With 2 in flight the phone encodes frame N+1 while the PC works on frame N (two-stage pipeline). The
// PC never queues: it analyses the latest frame and answers "skipped" to the ones it replaced.
// Only the camera thread adds pending frames and only the receiver removes them, so "check < 2, then
// add" cannot overshoot; the pending list is still guarded by a lock because both threads touch it.

package com.ultralytics.yolo

import android.graphics.Bitmap
import android.graphics.RectF
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException

class RemotePredictor(val address: String) {
    companion object {
        private const val TAG = "LandingRemote"
        const val MAX_IN_FLIGHT = 2
        const val JPEG_QUALITY = 85
        private const val CONNECT_TIMEOUT_MS = 500
        // The receiver waits for the start of an answer POLL_MS at a time: silence is normal with no frame
        // pending (rest, pause), so only a pending frame older than ANSWER_TIMEOUT_NS means a lost connection.
        private const val POLL_MS = 250
        private const val ANSWER_TIMEOUT_NS = 1_000_000_000L
        private const val READ_TIMEOUT_MS = 1000 // inside an answer already started
        private const val RECONNECT_INTERVAL_NS = 1_000_000_000L
        private const val SUMMARY_PERIOD_NS = 10_000_000_000L
        private val MAGIC_FRAME = "LDF1".toByteArray(Charsets.US_ASCII)
        private val MAGIC_RESULT = "LDR1".toByteArray(Charsets.US_ASCII)
    }

    private val host = address.substringBeforeLast(":")
    private val port = address.substringAfterLast(":").toIntOrNull() ?: 5005

    // Set by YOLOView on the camera thread before each send().
    var maskClasses: Set<String>? = null
    var cameraRotationDegrees = 0
    var captureTimestampNs = 0L // CameraX timestamp of the frame (sent to the PC, for future clips)
    var frameStartNs = 0L // System.nanoTime() when the frame reached onFrame (start of the latency)
    @Volatile var timingLogs = false // also read by the receiver thread

    /** Called on the receiver thread with every answer of the PC (frames the PC skipped give no call). */
    @Volatile var onAnswer: ((YOLOResult) -> Unit)? = null

    /** True while the TCP connection to the PC is open. */
    val connected: Boolean get() = connection?.closed == false

    @Volatile private var connection: Connection? = null
    private var nextConnectNs = 0L // camera thread only
    private var nextId = 0 // camera thread only
    private val jpegBuffer = ByteArrayOutputStream(256 * 1024) // camera thread only
    private var labels: List<String> = emptyList() // receiver thread only
    private val classIndex = HashMap<String, Int>() // class name → index (order of first appearance)

    /** A frame sent and not yet answered. sentNs is set once the frame is fully written. */
    private class Pending(val id: Int, val frameStartNs: Long, val width: Int, val height: Int) {
        var sentNs = 0L
    }

    /**
     * One TCP connection with its own pending frames and receiver thread. When it fails it is closed for
     * good (pending frames dropped, slots free) and the camera thread opens a new one.
     */
    private inner class Connection(val socket: Socket) {
        val input = DataInputStream(socket.getInputStream().buffered())
        val output = DataOutputStream(socket.getOutputStream().buffered(256 * 1024))
        val pending = ArrayDeque<Pending>() // guarded by synchronized(pending)
        @Volatile var closed = false
        val receiver = Thread({ receiveLoop(this) }, "LandingRemoteReceiver").apply { isDaemon = true }

        fun pendingCount() = synchronized(pending) { pending.size }

        /** Age of the oldest frame still waiting for its answer (0 = none). */
        fun oldestPendingAgeNs(): Long = synchronized(pending) {
            val sent = pending.firstOrNull()?.sentNs ?: 0L
            if (sent == 0L) 0L else System.nanoTime() - sent
        }

        /** Takes the pending frame [id] out (frees its slot), dropping older ones that will never be answered. */
        fun takePending(id: Int): Pending? = synchronized(pending) {
            while (pending.isNotEmpty()) {
                val p = pending.removeFirst()
                if (p.id == id) return p
            }
            null
        }

        /** Closes the connection; [reason] = an error (counted as a disconnection), null = closed by us. */
        fun close(reason: String?) {
            synchronized(this) {
                if (closed) return
                closed = true
            }
            if (reason != null) {
                Log.w(TAG, "Connessione al PC persa ($address): $reason")
                for (st in allStats) st.addDisconnection()
            }
            try { socket.close() } catch (_: IOException) {} // also wakes up the receiver blocked on read
            synchronized(pending) { pending.clear() }
        }
    }

    // ------------------------------------------------------------------------------------------
    // Camera thread: (re)connect, check the slots, encode and send
    // ------------------------------------------------------------------------------------------

    /**
     * Camera thread, before the bitmap conversion: true if a frame can be sent now (connected and fewer than
     * [maxInFlight] frames waiting; YOLOView passes 1 at rest, so the rest timer counts from the answer).
     * Not connected: tries again at most once a second (connect waits up to CONNECT_TIMEOUT_MS).
     */
    fun readyToSend(maxInFlight: Int = MAX_IN_FLIGHT): Boolean {
        var c = connection
        if (c != null && c.closed) {
            connection = null
            c = null
            nextConnectNs = System.nanoTime() + RECONNECT_INTERVAL_NS
        }
        if (c == null) {
            if (System.nanoTime() < nextConnectNs) return false
            c = connect() ?: return false
        }
        return c.pendingCount() < maxInFlight
    }

    /** Camera thread: JPEG of the camera bitmap and send. Call only after readyToSend() returned true. */
    fun send(bitmap: Bitmap, origWidth: Int, origHeight: Int, rotateForCamera: Boolean) {
        val c = connection ?: return
        try {
            // 1. JPEG of the camera bitmap as it is (not rotated: the PC rotates, it is cheaper there).
            val t0 = System.nanoTime()
            jpegBuffer.reset()
            bitmap.compress(Bitmap.CompressFormat.JPEG, JPEG_QUALITY, jpegBuffer)
            val t1 = System.nanoTime()

            // 2. Take the slot BEFORE writing, so the answer always finds its frame.
            val id = nextId++
            val p = Pending(id, frameStartNs, origWidth, origHeight)
            synchronized(c.pending) { c.pending.addLast(p) }

            // 3. Send.
            val header = JSONObject()
                .put("id", id)
                .put("t", captureTimestampNs)
                .put("rot", if (rotateForCamera) cameraRotationDegrees else 0)
                .put("masks", JSONArray(maskClasses?.toList() ?: listOf("*")))
                .toString().toByteArray(Charsets.UTF_8)
            c.output.write(MAGIC_FRAME)
            c.output.writeInt(header.size)
            c.output.writeInt(jpegBuffer.size())
            c.output.write(header)
            jpegBuffer.writeTo(c.output)
            c.output.flush()
            val t2 = System.nanoTime()
            synchronized(c.pending) { p.sentNs = t2 }
            val bytes = jpegBuffer.size() + header.size + 12
            for (st in allStats) st.addSent(jpegNs = t1 - t0, sendNs = t2 - t1, bytes = bytes)
            logStats.maybeLog()
        } catch (e: IOException) {
            c.close(e.message ?: "errore di invio")
        }
    }

    private fun connect(): Connection? {
        return try {
            val s = Socket()
            s.tcpNoDelay = true // small messages go out at once (no Nagle delay)
            s.connect(InetSocketAddress(host, port), CONNECT_TIMEOUT_MS)
            val c = Connection(s)
            connection = c
            c.receiver.start()
            Log.i(TAG, "Connesso al PC $address")
            c
        } catch (e: IOException) {
            nextConnectNs = System.nanoTime() + RECONNECT_INTERVAL_NS
            if (connectFailures++ % 10 == 0) Log.w(TAG, "PC $address non raggiungibile: ${e.message}")
            null
        }
    }

    /** Closes the connection (view stopped or remote mode switched off). */
    fun close() {
        connection?.close(null)
        connection = null
    }

    // ------------------------------------------------------------------------------------------
    // Receiver thread: one answer at a time, passed on at once
    // ------------------------------------------------------------------------------------------

    private fun receiveLoop(c: Connection) {
        try {
            while (!c.closed) {
                // Wait for the start of an answer a little at a time: silence is normal when nothing is
                // pending (rest rhythm, pause); a frame pending for too long means a lost connection.
                c.socket.soTimeout = POLL_MS
                val first = try {
                    c.input.readByte()
                } catch (_: SocketTimeoutException) {
                    if (c.oldestPendingAgeNs() > ANSWER_TIMEOUT_NS) throw IOException("nessuna risposta da 1 s")
                    logStats.maybeLog()
                    continue
                }
                c.socket.soTimeout = READ_TIMEOUT_MS
                val result = readAnswer(c, first) ?: continue
                onAnswer?.invoke(result)
                logStats.maybeLog()
            }
        } catch (e: IOException) {
            c.close(e.message ?: "connessione chiusa") // no effect if we closed it ourselves
        } catch (e: Exception) {
            Log.e(TAG, "Errore nella ricezione dal PC", e)
            c.close(e.message ?: "errore")
        }
    }

    /** Reads the rest of one answer (its first byte already read). null = a frame the PC skipped. */
    private fun readAnswer(c: Connection, firstByte: Byte): YOLOResult? {
        val inp = c.input
        val magic = ByteArray(4)
        magic[0] = firstByte
        inp.readFully(magic, 1, 3)
        if (!magic.contentEquals(MAGIC_RESULT)) throw IOException("risposta non valida dal PC")
        val headerLen = inp.readInt()
        val maskLen = inp.readInt()
        val headerBytes = ByteArray(headerLen)
        inp.readFully(headerBytes)
        val maskBytes = ByteArray(maskLen)
        inp.readFully(maskBytes)
        val receivedNs = System.nanoTime()
        val header = JSONObject(String(headerBytes, Charsets.UTF_8))

        // Answers come in order. Taking the frame out frees its slot: the camera thread can send the
        // next frame while this answer is still being converted.
        val id = header.getInt("id")
        val frame = c.takePending(id) ?: throw IOException("risposta per un frame sconosciuto ($id)")
        if (header.optBoolean("skipped")) {
            for (st in allStats) st.addSkipped()
            return null
        }

        val ms = header.optJSONObject("ms")
        val decMs = ms?.optDouble("dec") ?: 0.0
        val netMs = ms?.optDouble("net") ?: 0.0
        val postMs = ms?.optDouble("post") ?: 0.0
        val result = toResult(header, maskBytes, frame.width, frame.height, decMs, netMs, postMs)
        val sentNs = synchronized(c.pending) { frame.sentNs }
        val rttMs = (receivedNs - sentNs) / 1e6
        val latencyMs = (receivedNs - frame.frameStartNs) / 1e6
        for (st in allStats) st.addAnswer(rttMs, latencyMs, decMs, netMs, postMs)
        if (timingLogs) {
            Log.i(TAG, "frame $id | ${result.boxes.size} ril. | andata-ritorno %.1f ms | latenza %.1f ms | PC: decod %.1f rete %.1f post %.1f ms"
                .format(rttMs, latencyMs, decMs, netMs, postMs))
        }
        return result
    }

    /** Answer header + packed masks → the same YOLOResult the local Segmenter builds. */
    private fun toResult(
        header: JSONObject, maskBytes: ByteArray, width: Int, height: Int,
        decMs: Double, netMs: Double, postMs: Double
    ): YOLOResult {
        val gw = header.optInt("w")
        val gh = header.optInt("h")
        val bytesPerMask = (gw * gh + 7) / 8
        val boxes = ArrayList<Box>()
        val masks = ArrayList<List<List<Float>>>()
        val det = header.optJSONArray("det") ?: JSONArray()
        for (k in 0 until det.length()) {
            val d = det.getJSONArray(k)
            val name = d.getString(0)
            val index = classIndex.getOrPut(name) { classIndex.size }
            val norm = RectF(
                d.getDouble(2).toFloat(), d.getDouble(3).toFloat(),
                d.getDouble(4).toFloat(), d.getDouble(5).toFloat()
            )
            val rect = RectF(norm.left * width, norm.top * height, norm.right * width, norm.bottom * height)
            boxes.add(Box(index, name, d.getDouble(1).toFloat(), rect, norm))
            val m = d.optInt(6, -1)
            masks.add(if (m < 0) emptyList() else unpackMask(maskBytes, m * bytesPerMask, gw, gh))
        }
        if (labels.size != classIndex.size) {
            labels = classIndex.entries.sortedBy { it.value }.map { it.key }
        }
        return YOLOResult(
            origShape = Size(width, height),
            boxes = boxes,
            masks = Masks(masks, null),
            speed = decMs + netMs + postMs,
            preMs = decMs,
            inferenceMs = netMs,
            postMs = postMs,
            accelerator = "PC",
            names = labels
        )
    }

    /** gh rows of gw values 0/1 from the bits starting at [offset]. */
    private fun unpackMask(bytes: ByteArray, offset: Int, gw: Int, gh: Int): List<List<Float>> =
        List(gh) { y ->
            val row = FloatArray(gw)
            for (x in 0 until gw) {
                val bit = y * gw + x
                if ((bytes[offset + (bit shr 3)].toInt() shr (7 - (bit and 7))) and 1 == 1) row[x] = 1f
            }
            row.asList()
        }

    // ------------------------------------------------------------------------------------------
    // Statistics. Two independent copies of the same counters:
    //  - logStats: averages every 10 s in logcat (tag LandingRemote), always (measuring prototype);
    //  - pullStats: read and reset by the app with takeStats() (getRemoteStats from Dart), so the
    //    app writes them in its session log next to its own summary.
    // Written by the camera and receiver threads, read by the main thread: every method is synchronized.
    // ------------------------------------------------------------------------------------------
    private var connectFailures = 0
    private val logStats = Stats()
    private val pullStats = Stats()
    private val allStats = listOf(logStats, pullStats)

    /** Averages since the previous call (then reset), plus the connection state. */
    fun takeStats(): Map<String, Any> = pullStats.snapshot(reset = true) + mapOf(
        "connected" to connected,
        "address" to address,
    )

    private class Stats {
        private var windowStart = System.nanoTime()
        private var sent = 0; private var answers = 0; private var skipped = 0; private var disconnections = 0
        private var jpegNs = 0L; private var sendNs = 0L; private var bytes = 0L
        private var rtt = 0.0; private var rttMax = 0.0; private var latency = 0.0; private var latencyMax = 0.0
        private var dec = 0.0; private var net = 0.0; private var post = 0.0

        @Synchronized fun addSent(jpegNs: Long, sendNs: Long, bytes: Int) {
            sent++; this.jpegNs += jpegNs; this.sendNs += sendNs; this.bytes += bytes
        }

        @Synchronized fun addSkipped() { skipped++ }
        @Synchronized fun addDisconnection() { disconnections++ }

        @Synchronized fun addAnswer(rtt: Double, latency: Double, dec: Double, net: Double, post: Double) {
            answers++; this.rtt += rtt; this.latency += latency; this.dec += dec; this.net += net; this.post += post
            rttMax = maxOf(rttMax, rtt); latencyMax = maxOf(latencyMax, latency)
        }

        /** Averages over the window (times in ms, sizes in KB, bandwidth in Mbit/s). */
        @Synchronized fun snapshot(reset: Boolean): Map<String, Any> {
            val s = (System.nanoTime() - windowStart) / 1e9
            val a = maxOf(answers, 1)
            val n = maxOf(sent, 1)
            val map = mapOf(
                "seconds" to s, "answersPerS" to answers / s, "sent" to sent, "answers" to answers,
                "skipped" to skipped, "disconnections" to disconnections,
                "jpegMs" to jpegNs / 1e6 / n, "jpegKB" to bytes / 1024.0 / n, "sendMs" to sendNs / 1e6 / n,
                "mbitPerS" to bytes * 8 / 1e6 / s,
                "rttMs" to rtt / a, "rttMaxMs" to rttMax, "latencyMs" to latency / a, "latencyMaxMs" to latencyMax,
                "pcDecodeMs" to dec / a, "pcNetMs" to net / a, "pcPostMs" to post / a,
            )
            if (reset) {
                windowStart = System.nanoTime()
                sent = 0; answers = 0; skipped = 0; disconnections = 0
                jpegNs = 0; sendNs = 0; bytes = 0
                rtt = 0.0; rttMax = 0.0; latency = 0.0; latencyMax = 0.0; dec = 0.0; net = 0.0; post = 0.0
            }
            return map
        }

        /** Every 10 s: one line in logcat, then a new window. Called by both threads. */
        @Synchronized fun maybeLog() {
            if (System.nanoTime() - windowStart < SUMMARY_PERIOD_NS) return
            val m = snapshot(reset = true)
            fun d(key: String) = m[key] as Double
            Log.i(TAG, ("%.1f risposte/s (%d inviati, %d saltati, %d disconnessioni) | JPEG %.1f ms, %.0f KB | " +
                "invio %.1f ms | banda %.1f Mbit/s | andata-ritorno %.1f ms (max %.0f) | latenza %.1f ms (max %.0f) | " +
                "PC: decod %.1f rete %.1f post %.1f ms").format(
                d("answersPerS"), m["sent"], m["skipped"], m["disconnections"], d("jpegMs"), d("jpegKB"),
                d("sendMs"), d("mbitPerS"), d("rttMs"), d("rttMaxMs"), d("latencyMs"), d("latencyMaxMs"),
                d("pcDecodeMs"), d("pcNetMs"), d("pcPostMs")))
        }
    }
}
