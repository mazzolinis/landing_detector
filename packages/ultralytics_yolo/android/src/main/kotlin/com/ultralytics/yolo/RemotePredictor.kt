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
//              JPEG clockwise to make it upright, "masks": [class names whose masks are wanted],
//              "act": true in action (2 frames in flight), false at rest}
//   PC → phone, exactly one answer per frame, in the same order:
//     "LDR1" | u32 header length | u32 mask bytes length | header (JSON) | mask bytes
//     header: {"id", "skipped": bool, "w", "h": mask grid, "ms": {"dec", "net", "post"} server times,
//              "det": [[class name, conf, x1, y1, x2, y2 (normalized to the upright frame), mask index or -1]],
//              "clk": {"rx0", "rx1": first and last byte of the frame received, "tx": answer sent; ns of the
//                      PC clock, see ClockSync}}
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
//
// Wi-Fi (pipeline P, point 1 bis): a low-latency WifiLock is held while the predictor exists, and the
// statistics carry the Wi-Fi link (signal, speed, band). Every answer says where its time went
// (outbound / PC / return, see ClockSync); a frame answered after more than SLOW_FRAME_NS gets a line in
// logcat and is counted in the statistics, to find out where the short Wi-Fi stalls happen.
//
// Reconnection (pipeline P, point 1): a connection is closed after 1 s with a frame and no answer
// (ANSWER_TIMEOUT_NS) or at the first socket error. The first new attempt starts at once (next camera
// frame) if the lost connection had answered, then one per second (RECONNECT_INTERVAL_NS). failedAttempts counts the attempts in a row that
// gave nothing: a connect that fails, or a new connection closed before its first answer. Any answer
// sets it back to 0. The app reads it (getRemoteLink) to tell a short Wi-Fi delay (no sound) from a
// lost PC (warning sound).

package com.ultralytics.yolo

import android.content.Context
import android.graphics.Bitmap
import android.graphics.RectF
import android.net.wifi.WifiManager
import android.os.Build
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
import java.util.concurrent.atomic.AtomicInteger

class RemotePredictor(val address: String, context: Context) {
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
        // A frame whose answer starts arriving more than this after the phone began sending it is "slow".
        private const val SLOW_FRAME_NS = 300_000_000L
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

    /** Reconnection attempts in a row that gave no answer (0 = the PC answers). Camera and receiver threads. */
    val failedAttempts = AtomicInteger(0)

    @Volatile private var connection: Connection? = null
    private var nextConnectNs = 0L // camera thread only
    private var nextId = 0 // camera thread only
    private val jpegBuffer = ByteArrayOutputStream(256 * 1024) // camera thread only
    private var labels: List<String> = emptyList() // receiver thread only
    private val classIndex = HashMap<String, Int>() // class name → index (order of first appearance)
    private var activeSending = true // camera thread only: false at rest (1 frame in flight), sent to the PC

    // Wi-Fi in low-latency mode for the whole life of the predictor (released in close()): no Wi-Fi power
    // save and fewer scans. Android applies it only with the screen on, the app in the foreground and the
    // phone connected to an access point (no effect when the phone is the hotspot or with the USB cable).
    private val wifiManager = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
    private val wifiLock: WifiManager.WifiLock? = try {
        // Below Android 10 the low-latency mode does not exist: the older "high performance" mode instead.
        @Suppress("DEPRECATION")
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                   else WifiManager.WIFI_MODE_FULL_HIGH_PERF
        wifiManager?.createWifiLock(mode, "landing_detector:remote")?.apply {
            setReferenceCounted(false) // one acquire, one release, whatever happens
            acquire()
            Log.i(TAG, "Wi-Fi a bassa latenza richiesto")
        }
    } catch (e: Exception) {
        Log.w(TAG, "Wi-Fi a bassa latenza non disponibile: ${e.message}")
        null
    }

    /**
     * A frame sent and not yet answered. sendStartNs: the phone starts writing it (after the JPEG);
     * sentNs: fully written (handed to the system, not yet arrived).
     */
    private class Pending(
        val id: Int, val frameStartNs: Long, val width: Int, val height: Int, val sendStartNs: Long
    ) {
        var sentNs = 0L
    }

    /** Where the time of one answered frame went, in phone milliseconds. */
    private class Split(val outMs: Double, val pcMs: Double, val backMs: Double)

    /**
     * Phone and PC clocks count from different origins (each machine's boot), so a PC time is converted to
     * phone time with an estimated offset, as NTP does. For each answer:
     *   t1 phone starts writing the frame, t2 first byte of the frame on the PC,
     *   t3 PC sends the answer,            t4 first byte of the answer on the phone.
     *   network time = (t4 - t1) - (t3 - t2)  (first bytes: outbound + return)
     *   offset       = ((t2 - t1) + (t3 - t4)) / 2  (exact if outbound and return take the same time)
     * The offset is taken from the answer with the shortest network time, where both directions are short:
     * the error is at most half of that time (a few ms). Minimum over the current and the previous 10 s
     * windows, so a slow drift between the two clocks is followed. Receiver thread only.
     */
    private class ClockSync {
        private var bestNs = Long.MAX_VALUE; private var bestOffset = 0L // current window
        private var prevNs = Long.MAX_VALUE; private var prevOffset = 0L // previous window
        private var windowStart = System.nanoTime()

        /** Adds one answer (PC times in PC ns) and splits its time; null if the PC sent no times. */
        fun split(t1: Long, t2: Long, t2End: Long, t3: Long, t4: Long): Split? {
            if (t2 == 0L || t2End == 0L || t3 == 0L) return null // older server, no times
            val now = System.nanoTime()
            if (now - windowStart > SUMMARY_PERIOD_NS) {
                prevNs = bestNs; prevOffset = bestOffset; bestNs = Long.MAX_VALUE; windowStart = now
            }
            val networkNs = (t4 - t1) - (t3 - t2)
            if (networkNs < bestNs) { bestNs = networkNs; bestOffset = ((t2 - t1) + (t3 - t4)) / 2 }
            val offset = if (bestNs <= prevNs) bestOffset else prevOffset
            // PC times → phone times: t_phone = t_pc - offset.
            val frameOnPc = t2End - offset // whole frame arrived on the PC
            val answerSent = t3 - offset
            return Split((frameOnPc - t1) / 1e6, (t3 - t2End) / 1e6, (t4 - answerSent) / 1e6)
        }
    }

    /**
     * One TCP connection with its own pending frames and receiver thread. When it fails it is closed for
     * good (pending frames dropped, slots free) and the camera thread opens a new one.
     */
    private inner class Connection(val socket: Socket) {
        val input = DataInputStream(socket.getInputStream().buffered())
        val output = DataOutputStream(socket.getOutputStream().buffered(256 * 1024))
        val pending = ArrayDeque<Pending>() // guarded by synchronized(pending)
        val clock = ClockSync() // receiver thread only
        @Volatile var closed = false
        @Volatile var answered = false // at least one answer arrived on this connection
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
                // A connection that never answered was a failed attempt; one that answered was the loss itself.
                if (!answered) failedAttempts.incrementAndGet()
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
     * Not connected: the first attempt after a loss at once, then at most once a second (connect waits up
     * to CONNECT_TIMEOUT_MS).
     */
    fun readyToSend(maxInFlight: Int = MAX_IN_FLIGHT): Boolean {
        activeSending = maxInFlight > 1
        var c = connection
        if (c != null && c.closed) {
            connection = null
            // A connection that answered was lost: first attempt at once. One that never answered waits a
            // second like a failed connect: with the cable (adb reverse) and the server off, adbd on the
            // phone accepts the connection and closes it at once, so connect() never fails and without
            // this wait the phone would reconnect (and encode a JPEG) at every camera frame.
            nextConnectNs = if (c.answered) 0L else System.nanoTime() + RECONNECT_INTERVAL_NS
            c = null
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
            val p = Pending(id, frameStartNs, origWidth, origHeight, sendStartNs = t1)
            synchronized(c.pending) { c.pending.addLast(p) }

            // 3. Send. "act": the phone is in action (the PC reports pauses between frames only then).
            val header = JSONObject()
                .put("id", id)
                .put("t", captureTimestampNs)
                .put("rot", if (rotateForCamera) cameraRotationDegrees else 0)
                .put("masks", JSONArray(maskClasses?.toList() ?: listOf("*")))
                .put("act", activeSending)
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
            maybeLogStats()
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
            failedAttempts.incrementAndGet()
            if (connectFailures++ % 10 == 0) Log.w(TAG, "PC $address non raggiungibile: ${e.message}")
            null
        }
    }

    /** Closes the connection (view stopped or remote mode switched off) and gives the Wi-Fi back. */
    fun close() {
        connection?.close(null)
        connection = null
        if (wifiLock?.isHeld == true) wifiLock.release()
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
                    maybeLogStats()
                    continue
                }
                val firstByteNs = System.nanoTime() // the answer starts arriving (t4 of ClockSync)
                c.socket.soTimeout = READ_TIMEOUT_MS
                val result = readAnswer(c, first, firstByteNs) ?: continue
                onAnswer?.invoke(result)
                maybeLogStats()
            }
        } catch (e: IOException) {
            c.close(e.message ?: "connessione chiusa") // no effect if we closed it ourselves
        } catch (e: Exception) {
            Log.e(TAG, "Errore nella ricezione dal PC", e)
            c.close(e.message ?: "errore")
        }
    }

    /** Reads the rest of one answer (its first byte already read). null = a frame the PC skipped. */
    private fun readAnswer(c: Connection, firstByte: Byte, firstByteNs: Long): YOLOResult? {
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
        c.answered = true // also a skipped frame: the PC is alive
        failedAttempts.set(0)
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

        // Where the time went: outbound (phone starts writing → whole frame on the PC), PC, return.
        val clk = header.optJSONObject("clk")
        val split = clk?.let {
            c.clock.split(frame.sendStartNs, it.optLong("rx0"), it.optLong("rx1"), it.optLong("tx"), firstByteNs)
        }
        val totalNs = firstByteNs - frame.sendStartNs
        val slow = totalNs > SLOW_FRAME_NS
        for (st in allStats) st.addAnswer(rttMs, latencyMs, decMs, netMs, postMs, totalNs / 1e6, split, slow)
        val splitText = if (split == null) "andata e ritorno non separabili (server senza tempi)"
            else "andata %.0f + PC %.0f + ritorno %.0f ms".format(split.outMs, split.pcMs, split.backMs)
        if (slow) {
            // Always (also with the reduced log): these are the stalls to explain.
            Log.w(TAG, "frame $id LENTO: %.0f ms dall'invio alla risposta = %s | scrittura sul telefono %.0f ms | %s"
                .format(totalNs / 1e6, splitText, (sentNs - frame.sendStartNs) / 1e6, describeWifi(wifiInfo())))
        } else if (timingLogs) {
            Log.i(TAG, "frame $id | ${result.boxes.size} ril. | andata-ritorno %.1f ms | latenza %.1f ms | %s | PC: decod %.1f rete %.1f post %.1f ms"
                .format(rttMs, latencyMs, splitText, decMs, netMs, postMs))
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
        val masks = ArrayList<ByteArray>() // one per detection, as the local Segmenter with byteMasks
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
            masks.add(if (m < 0) ByteArray(0) else unpackMask(maskBytes, m * bytesPerMask, gw * gh))
        }
        if (labels.size != classIndex.size) {
            labels = classIndex.entries.sortedBy { it.value }.map { it.key }
        }
        return YOLOResult(
            origShape = Size(width, height),
            boxes = boxes,
            masks = Masks(emptyList(), null, masks, gw, gh),
            speed = decMs + netMs + postMs,
            preMs = decMs,
            inferenceMs = netMs,
            postMs = postMs,
            accelerator = "PC",
            names = labels
        )
    }

    /** [cells] values 0/1 (one byte per cell, row by row) from the bits starting at [offset]. */
    private fun unpackMask(bytes: ByteArray, offset: Int, cells: Int): ByteArray {
        val out = ByteArray(cells)
        for (bit in 0 until cells) {
            out[bit] = ((bytes[offset + (bit shr 3)].toInt() shr (7 - (bit and 7))) and 1).toByte()
        }
        return out
    }

    // ------------------------------------------------------------------------------------------
    // Wi-Fi link
    // ------------------------------------------------------------------------------------------

    /**
     * The Wi-Fi link right now: signal (dBm), link speeds (Mbit/s, what the radio negotiates, not the real
     * throughput), frequency (MHz → band) and whether our low-latency lock is held. Only "wifiLock" when
     * the phone is not connected to an access point (e.g. it is the hotspot itself). getConnectionInfo is
     * deprecated since Android 12 but still works; signal and speeds need no location permission.
     */
    private fun wifiInfo(): Map<String, Any> {
        val lock = mapOf("wifiLock" to (wifiLock?.isHeld == true))
        val info = try {
            @Suppress("DEPRECATION")
            wifiManager?.connectionInfo
        } catch (_: Exception) {
            null
        }
        if (info == null || info.frequency <= 0) return lock
        val map = mutableMapOf<String, Any>(
            "wifiRssi" to info.rssi, "wifiLinkMbps" to info.linkSpeed, "wifiMhz" to info.frequency
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            map["wifiTxMbps"] = info.txLinkSpeedMbps // phone → access point: the direction of the frames
            map["wifiRxMbps"] = info.rxLinkSpeedMbps
        }
        return map + lock
    }

    private fun describeWifi(w: Map<String, Any>): String {
        val lock = if (w["wifiLock"] == true) "bassa latenza" else "senza bassa latenza"
        val mhz = w["wifiMhz"] as? Int ?: return "Wi-Fi non collegato a un router ($lock)"
        val band = if (mhz < 3000) "2.4" else if (mhz < 5925) "5" else "6"
        val speeds = if (w.containsKey("wifiTxMbps")) "invio ${w["wifiTxMbps"]} / ricezione ${w["wifiRxMbps"]}"
            else "${w["wifiLinkMbps"]}"
        return "Wi-Fi ${w["wifiRssi"]} dBm, $band GHz, $speeds Mbit/s, $lock"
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

    /** Averages since the previous call (then reset), plus the connection state and the Wi-Fi link. */
    fun takeStats(): Map<String, Any> = pullStats.snapshot(reset = true) + wifiInfo() + mapOf(
        "connected" to connected,
        "address" to address,
    )

    /** Every 10 s a line in logcat (the Wi-Fi is read only then). */
    private fun maybeLogStats() = logStats.maybeLog { describeWifi(wifiInfo()) }

    private class Stats {
        private var windowStart = System.nanoTime()
        private var sent = 0; private var answers = 0; private var skipped = 0; private var disconnections = 0
        private var jpegNs = 0L; private var sendNs = 0L; private var bytes = 0L
        private var rtt = 0.0; private var rttMax = 0.0; private var latency = 0.0; private var latencyMax = 0.0
        private var dec = 0.0; private var net = 0.0; private var post = 0.0
        // Answers with outbound / PC / return times (servers that send them) and slow frames.
        private var splits = 0; private var out = 0.0; private var outMax = 0.0; private var back = 0.0; private var backMax = 0.0
        private var slow = 0; private var worstMs = 0.0; private var worst: Split? = null

        @Synchronized fun addSent(jpegNs: Long, sendNs: Long, bytes: Int) {
            sent++; this.jpegNs += jpegNs; this.sendNs += sendNs; this.bytes += bytes
        }

        @Synchronized fun addSkipped() { skipped++ }
        @Synchronized fun addDisconnection() { disconnections++ }

        @Synchronized fun addAnswer(
            rtt: Double, latency: Double, dec: Double, net: Double, post: Double,
            totalMs: Double, split: Split?, isSlow: Boolean
        ) {
            answers++; this.rtt += rtt; this.latency += latency; this.dec += dec; this.net += net; this.post += post
            rttMax = maxOf(rttMax, rtt); latencyMax = maxOf(latencyMax, latency)
            if (split != null) {
                splits++; out += split.outMs; back += split.backMs
                outMax = maxOf(outMax, split.outMs); backMax = maxOf(backMax, split.backMs)
            }
            if (isSlow) {
                slow++
                if (totalMs > worstMs) { worstMs = totalMs; worst = split }
            }
        }

        /** Averages over the window (times in ms, sizes in KB, bandwidth in Mbit/s). */
        @Synchronized fun snapshot(reset: Boolean): Map<String, Any> {
            val s = (System.nanoTime() - windowStart) / 1e9
            val a = maxOf(answers, 1)
            val n = maxOf(sent, 1)
            val map = mutableMapOf<String, Any>(
                "seconds" to s, "answersPerS" to answers / s, "sent" to sent, "answers" to answers,
                "skipped" to skipped, "disconnections" to disconnections,
                "jpegMs" to jpegNs / 1e6 / n, "jpegKB" to bytes / 1024.0 / n, "sendMs" to sendNs / 1e6 / n,
                "mbitPerS" to bytes * 8 / 1e6 / s,
                "rttMs" to rtt / a, "rttMaxMs" to rttMax, "latencyMs" to latency / a, "latencyMaxMs" to latencyMax,
                "pcDecodeMs" to dec / a, "pcNetMs" to net / a, "pcPostMs" to post / a,
                "slow" to slow,
            )
            if (splits > 0) {
                map += mapOf("outMs" to out / splits, "outMaxMs" to outMax, "backMs" to back / splits, "backMaxMs" to backMax)
            }
            if (slow > 0) {
                map["slowWorstMs"] = worstMs
                worst?.let { map += mapOf("slowOutMs" to it.outMs, "slowPcMs" to it.pcMs, "slowBackMs" to it.backMs) }
            }
            if (reset) {
                windowStart = System.nanoTime()
                sent = 0; answers = 0; skipped = 0; disconnections = 0
                jpegNs = 0; sendNs = 0; bytes = 0
                rtt = 0.0; rttMax = 0.0; latency = 0.0; latencyMax = 0.0; dec = 0.0; net = 0.0; post = 0.0
                splits = 0; out = 0.0; outMax = 0.0; back = 0.0; backMax = 0.0
                slow = 0; worstMs = 0.0; worst = null
            }
            return map
        }

        /** Every 10 s: one line in logcat, then a new window. Called by both threads. */
        @Synchronized fun maybeLog(wifi: () -> String) {
            if (System.nanoTime() - windowStart < SUMMARY_PERIOD_NS) return
            val m = snapshot(reset = true)
            fun d(key: String) = m[key] as? Double ?: 0.0
            Log.i(TAG, ("%.1f risposte/s (%d inviati, %d saltati, %d disconnessioni, %d lenti) | JPEG %.1f ms, %.0f KB | " +
                "invio %.1f ms | banda %.1f Mbit/s | andata-ritorno %.1f ms (max %.0f) | andata %.1f (max %.0f) " +
                "ritorno %.1f (max %.0f) | latenza %.1f ms (max %.0f) | PC: decod %.1f rete %.1f post %.1f ms | %s").format(
                d("answersPerS"), m["sent"], m["skipped"], m["disconnections"], m["slow"], d("jpegMs"), d("jpegKB"),
                d("sendMs"), d("mbitPerS"), d("rttMs"), d("rttMaxMs"), d("outMs"), d("outMaxMs"),
                d("backMs"), d("backMaxMs"), d("latencyMs"), d("latencyMaxMs"),
                d("pcDecodeMs"), d("pcNetMs"), d("pcPostMs"), wifi()))
        }
    }
}
