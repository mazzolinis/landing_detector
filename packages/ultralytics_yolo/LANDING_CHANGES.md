# Local changes to ultralytics_yolo 0.7.2

This folder is a copy of the [ultralytics_yolo](https://pub.dev/packages/ultralytics_yolo) Flutter
plugin, version 0.7.2 (AGPL-3.0), modified for the landing detector app. The `example/`, `test/`,
`doc/` and `scripts/` folders of the original package were not copied.

Every change is marked with a `[landing_detector]` comment in the sources.

## Changes

1. **`maskClasses` streaming option**: names of the classes whose instance masks are built and
   streamed to Dart (null = all, the original behaviour). For the other classes the mask is not
   computed at all (no instance mask, no overlay paint) and the detection is sent without `mask`.
   - Dart: `YOLOStreamingConfig.maskClasses`, sent by `YOLOViewController.setStreamingConfig` and
     by the `YOLOView` creation parameters.
   - Kotlin: `YOLOStreamConfig.maskClasses`, parsed in `YOLOPlatformView`, passed to
     `BasePredictor.maskClasses`, applied in `Segmenter.generateCombinedMaskImage`; empty masks are
     skipped in `YOLOView.convertResultToStreamData`.
   - Reason: each 160x120 mask is converted to nested lists of boxed doubles and serialized value
     by value, which cost about 20 ms per detection and frame in the original code.
     With changes 3-5 a mask costs about 1-2 ms.

2. **Frequency check before the bitmap conversion** (`YOLOView.onFrame`): the original code
   converted every camera frame (about 30 per second) from YUV to a bitmap and only then discarded
   the frames it did not analyse. Now `shouldRunInference()` runs first (except while scanning a
   QR code). Measured afterwards: the conversion takes only about 1 ms, so the saving is small.

3. **Non-blocking hand-off to the main thread** (`YOLOPlatformView.sendStreamData`): the original
   code posted the results to the main thread and then waited (`CountDownLatch`, up to 100 ms) for
   the serialization to finish, so the analysis thread was idle about 20 ms per mask.
   Now the analysis thread continues at once. If the previous hand-off
   is still pending, its data is replaced by the newest (latest wins); dropped results are logged
   every 10 as `LandingTiming: risultati scartati`.

4. **Mask rows as typed arrays** (`YOLOView.convertResultToStreamData`): each row is a `DoubleArray`,
   which the Flutter codec copies in one block (`Float64List` in Dart), instead of 19,200 boxed
   doubles encoded one by one. `MapConverter.convertMaskData` uses `Float64List` rows without copying.
   Since change 9 the camera stream sends masks as bytes instead; this path remains for other callers.

5. **No colour overlay image when overlays are hidden** (`Segmenter.generateCombinedMaskImage`,
   `BasePredictor.buildOverlayImage` = `YOLOView.showOverlays`): the 640x480 colour image of the
   masks is only painted when the native overlay is visible.

6. **Timing logs** (Android only, for measurements), printed only with the streaming option
   `timingLogs: true` (Dart `YOLOStreamingConfig.timingLogs`, Kotlin `YOLOStreamConfig.timingLogs`):
   - Kotlin, tag `LandingTiming`, averages every 10 s: analysed frames, cycle time (action mode
     only), bitmap conversion, `predict`, conversion of the results for Dart, total `onFrame` time,
     masks per frame.
   - Dart (`YOLOView._handleDetectionResults`), printed as `LandingTiming dart`: latency from the
     native send to the Dart side, parsing of the results, time of the app's `onResult`.

7. **Thermal info** (Android only): `YOLOViewController.getThermalInfo()` returns the battery
   temperature, the Android thermal status (0-6) and the thermal headroom (1.0 = "severe").
   CPU/GPU temperatures are not accessible to apps.

8. **Network on a PC** (`RemotePredictor.kt`, new file; Android only): with the streaming option
   `remoteAddress` ("host:port", Dart `YOLOStreamingConfig.remoteAddress`, Kotlin
   `YOLOStreamConfig.remoteAddress`, parsed in both places of `YOLOPlatformView`), `YOLOView.onFrame`
   passes the frame to a `RemotePredictor` instead of the local predictor (which stays loaded). The
   predictor JPEG-encodes the camera bitmap, sends it over TCP to the app's PC server
   (`server/landing_server.py`) with frame number, capture timestamp, rotation and wanted mask
   classes, and turns each answer (boxes + bit-packed masks on the grid) into the same `YOLOResult`
   the local `Segmenter` builds. Sending and receiving are separate: `onFrame` (analysis thread)
   sends a frame only if `RemotePredictor.readyToSend()` (connected, fewer than 2 frames waiting for
   an answer, 1 at rest) and otherwise drops it before the bitmap conversion, never waiting; a
   receiver thread per connection reads the answers and passes each one at once to
   `YOLOView.publishResult` (overlay, callbacks and streaming, moved out of `onFrame` unchanged and
   shared with the local path). `lastInferenceTime` is `@Volatile` (written by the receiver: the
   rest timer counts from the last answer). A frame pending for 1 s → connection closed, reconnect
   every 1 s from the analysis thread. Frames the PC skipped or never answered send nothing to Dart.
   Averages every 10 s in logcat, tag `LandingRemote`; one line per frame with `timingLogs`. The
   same averages are returned to Dart by `YOLOViewController.getRemoteStats()` (method channel
   `getRemoteStats` → `YOLOView.takeRemoteStats()`; averages since the previous call, then reset;
   null with the local network), so the app can write them in its own log.
   `YOLOView.stop()` closes the connection. The native overlay shows boxes only (no colour mask image).
9. **Masks as bytes in the camera stream** (Android only): `Predictor.byteMasks` (set by `YOLOView`
   for the stream) makes `Segmenter.generateCombinedMaskImage` fill one `ByteArray` per detection
   (w x h cells of the cropped mask grid, row by row, 1 = inside, empty array = class not in
   `maskClasses`) in the new `Masks.bytes` / `width` / `height`, instead of float matrices of boxed
   Floats; `RemotePredictor` unpacks the PC bits straight into the same bytes.
   `convertResultToStreamData` sends them as `maskBytes` (one block, `Uint8List` in Dart, 8 times
   less than rows of doubles: 77 KB instead of 614 KB for a 320x240 mask) with `maskWidth` /
   `maskHeight`; the Dart `YOLOResult` has the new fields `maskBytes`, `maskWidth`, `maskHeight`
   (`mask` stays null in the stream). The single-image API (`YOLOPlugin`) still uses float matrices.
10. **Wi-Fi diagnosis for the network on a PC** (Android only, `RemotePredictor.kt`, manifest):
   `RemotePredictor` takes a `Context` (passed by `YOLOView`) and holds a `WifiLock` in mode
   `WIFI_MODE_FULL_LOW_LATENCY` (`WIFI_MODE_FULL_HIGH_PERF` below Android 10) from creation to
   `close()`. The stats returned by `getRemoteStats()` add the Wi-Fi link (`wifiRssi`,
   `wifiLinkMbps`, `wifiTxMbps`, `wifiRxMbps`, `wifiMhz`, `wifiLock`), the average and maximum outbound
   / return times (`outMs`, `outMaxMs`, `backMs`, `backMaxMs`) and the frames answered more than 300 ms
   after sending (`slow`, `slowWorstMs`, `slowOutMs`, `slowPcMs`, `slowBackMs`). Outbound and return are
   split with the PC clock times of the answer (`clk`: `rx0`, `rx1`, `tx`) and an NTP-like offset
   (`ClockSync`). The frame header gains `act` (action/rest). The plugin manifest declares
   `WAKE_LOCK` and `ACCESS_WIFI_STATE` (normal permissions, no dialog).
11. **Reconnection to the PC** (Android only, `RemotePredictor.kt`): after a lost connection the
   first new attempt starts at once (then one per second, as before). `failedAttempts` counts the
   attempts in a row that gave nothing (failed connect, or a new connection closed before its first
   answer) and goes back to 0 with any answer. `YOLOViewController.getRemoteLink()` (new method
   `getRemoteLink`, `YOLOView.remoteLinkState()`) returns `connected` and `failedAttempts` without
   resetting anything, so the app can read it often. Only a connection that had answered gives the
   immediate attempt: one closed before its first answer waits a second like a failed connect (with
   `adb reverse` and the server off, adbd accepts and closes at once: without the wait the phone
   reconnected at every camera frame).

## Known caveats

- The original throttling (`inferenceFrequency`) counts the interval from the **end** of the
  previous analysis. The app therefore passes `inferenceFrequency: null` in action mode.
- After moving the plugin into this folder, a stale Kotlin incremental cache in
  `build/ultralytics_yolo` caused "Unresolved reference" errors; deleting that folder fixed it.
- iOS sources are unchanged (the `maskClasses` option is ignored there).
