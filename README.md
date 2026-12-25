# landing_detector

A Flutter application for Android (iOS support planned) that records a tchoukball court
from the sideline and emits an audible alert when a **landing** fault occurs, that is,
when a player lands inside the forbidden area while still holding the ball.

Detection relies on a **YOLO26-seg** instance segmentation model, trained separately, with
four classes: `ball`, `carrier_ground` (ball carrier with at least one foot on the ground),
`carrier_jump` (ball carrier in the air) and `forbidden_area`. Inference runs entirely on the
device.

A frame counts as a landing when the **feet** (bottom part of the mask) of a `carrier_ground`
overlap the forbidden area. The area is a fixed reference: at startup (and on demand) the app
calibrates it for 3 s, taking the per-cell median of the network's `forbidden_area` masks, and
the user confirms it. After that the network no longer changes it. The area can also be drawn or
corrected by hand with a brush (trace the outline, add, erase). The area is calibrated again
when the phone is moved (gyroscope and accelerometer) and whenever the app returns from the
background. A rolling score (+1 landing frame, −1 otherwise) triggers the alarm when it reaches
the threshold.

## Project Status

The project is under active development. Planned milestones:

- [✓] Sound playback triggered by a button
- [✓] Camera preview
- [✓] Model inference on camera frames
- [✓] Fault logic (feet/zone overlap and rolling score) with audible alert and debug overlay
- [✓] Replay of recorded videos on the PC (same network and fault logic, no phone)
- [ ] Analysis of recorded videos inside the app

## Requirements

- Flutter SDK (stable channel)
- Android SDK (installed through Android Studio)
- An Android device with USB debugging enabled

## Getting Started

```bash
flutter pub get
flutter test              # unit tests of the fault logic (no phone needed)
flutter run --profile     # on the phone; profile mode is faster than debug
```

The app opens on a start screen whose choices are saved on the phone:

- **Mode**: *Match* (clean screen, no log file) or *Test* (data collection: the log is always
  written to a file on the phone, one file per session).
- **Log** (Test only): *reduced* (one summary line every 10 s with analysis rate, timings,
  detections, battery temperature and thermal state, plus the main events) or *full* (also three
  lines per analysed frame). It can be changed during the session from the settings button.
- **Clip quality** (for the future micro-clips) and **orientation** (landscape, portrait or
  automatic; landscape and portrait stay locked for the whole session).

Log files: `adb pull /sdcard/Android/data/com.example.landing_detector/files/logs/. data_logs/scaricati/`
(a transit folder; `data_logs/LEGGIMI.md` lists the logs worth keeping).

To delete old logs from the phone, keeping the 10 newest (pull them first; run it with `echo rm`
instead of `rm` to see what would be deleted):

```bash
adb shell 'cd /sdcard/Android/data/com.example.landing_detector/files/logs && ls -t session_*.txt | tail -n +11 | xargs rm'
```

`flutter run` also prints hundreds of Android and camera messages, mostly at startup. To keep only
the app's lines:

```bash
flutter run --profile 2>&1 | grep --line-buffered -E '^(I/flutter|I/LandingTiming)|^[^A-Z]|^[A-Z][^/]|FAILURE|rror:|Exception' | tee data_logs/scaricati/test.txt
```

## Code layout

```
lib/
  main.dart                 entry point and root widget (LandingApp)
  config/                   tunable constants (constants.dart), plugin streaming config
  settings/                 start-screen choices (AppSettings), saved on the phone
  logic/                    pure Dart, unit tested: LandingLogic, FrameReport, ZoneState,
                            ZoneCalibrator, MotionMonitor, zone drawing on the mask grid
  logging/                  log level, session log file, periodic summary, thermal text
  ui/start/                 start screen: page, mode cards, option rows, logo
  ui/detection/             live screen: page (layout), controller (state: sensors, timers,
                            calibration, log, alarm, drawing), status pill, command bar,
                            settings sheet, overlay painter, grid <-> screen mapping
  ui/common/                theme (mode colours) and shared round buttons
test/                       same folders as lib/, plus test/helpers/ (fake detections, widget helpers)
```

## Screenshots without a phone

```bash
flutter test tool/screenshot_test.dart --update-goldens
```

Renders the start screen (portrait/landscape, Match/Test) to PNG files in `tool/screenshots/`
(ignored by git), with the real Roboto font and Material icons taken from the Flutter SDK.

## Replay of recorded videos on the PC

Two steps, from the "tchoukball landing project" folder with the Ultralytics venv active:

```bash
python landing_detector/tool/replay_video.py test_videos/*.mp4      # network → data_logs/replay/*.json
cd landing_detector
flutter test tool/replay_test.dart --dart-define=REPLAY=data_logs/replay
```

The first step runs the same `.tflite` model as the app on the PC, with the same thresholds and
mask grid, analysing one frame every 45 ms like the phone (`--all-frames` for every frame). The
second step feeds the detections to the app's `LandingLogic`: the zone is calibrated on the first
3 s of the video, then the whole video is analysed from the start. It prints the alarms with the
video time, saves a report next to each JSON and a table in `data_logs/replay/RIEPILOGO.txt`.

Annotations: for `uno.mp4`, the file `data_logs/replay/uno_landing.txt`, one time per line
(`#` starts a comment): `00:05.0` is a true landing, `? 00:03.7` a difficult moment that is not a
landing. The report lists detected landings with their delay, alarms on difficult moments and
other false alarms.

Options of the second step: `--dart-define=ZONE=frame` takes the zone from the network in every
frame instead of a fixed zone (for videos filmed by hand with a moving camera); `VERBOSE=true` prints
one line per frame. `replay_video.py` also accepts `.pt` models (run on the GPU) at any resolution,
to compare the phone network with a larger one on the same videos.

## Network on the PC (prototype)

The phone can send the camera frames to a PC with an NVIDIA GPU, which runs a larger network and
sends the detections back; zone, logic and alarm stay on the phone. Start the server (from the
"tchoukball landing project" folder, venv active):

```bash
python landing_detector/server/landing_server.py --model models/landing_s_1280_v8.pt   # port 5005
```

The network runs in FP16 (16-bit, about 1.6 times faster with practically the same detections); add
`--fp32` to go back to 32-bit for comparisons.

On the phone choose **Rete: PC** in the start screen and press Avvia: a search screen lists the PCs
running the server on the same network (phone hotspot or same Wi-Fi), with name, address, model and
precision; the last PC used is chosen again as soon as it is heard. Press **Collega** to start.
The server announces itself every second with a UDP broadcast on port 5006 (`--name` changes the
name shown, `--no-announce` turns it off). If the network blocks broadcasts, or with the USB cable,
choose **Indirizzo a mano**:

```bash
adb reverse tcp:5005 tcp:5005     # USB cable, then type 127.0.0.1:5005 on the phone
```

The address proposed the first time can be set at build time with
`--dart-define=PC_ADDRESS=host:port` (default `127.0.0.1:5005`).

Frames are 1280x960 JPEG (quality 85, ~130 KB, ~35 Mbit/s at 30 frames/s), at most 2 waiting for an
answer (1 at rest); each answer goes to the app as soon as it arrives. The
phone logs averages every 10 s (`adb logcat -s LandingRemote`: answers/s, JPEG time and size,
bandwidth, round trip, latency, PC times), the server prints its own. The same averages go into the
app's session log (Test mode) as a `COLLEGAMENTO` line after each `RIEPILOGO`.

Short Wi-Fi stalls: during the session the phone asks Android for low-latency Wi-Fi (no Wi-Fi power
save, fewer scans; effective only when the phone is connected to a router, not as a hotspot). The
`COLLEGAMENTO` line also shows the Wi-Fi link (signal in dBm, band, link speeds), the average
outbound (phone → whole frame on the PC) and return times, and the frames answered more than 300 ms
after sending (`LENTI`, with where the time of the worst one went). Each slow frame also gets a
`LENTO` line in `adb logcat -s LandingRemote`, and the server prints a `PAUSA` line (time with
milliseconds) when, during action, no data arrives for more than 300 ms: compare the two by time.

If no result arrives for 0.5 s during action (1.5 s at rest, 5 s after the start), in both modes the
screen gets an orange border and the message "il PC non risponde" / "camera o rete ferme". The
warning sound (different from the landing alarm, repeated every 5 s) starts only when the link is
really lost: with the network on the PC after 3 failed reconnection attempts in a row (the phone
drops a connection after 1 s without an answer, tries again at once, then once a second: ~2 s with
the server off), or anyway after 5 s without results; with the network on the phone after 2 s. A
short Wi-Fi delay therefore shows the border but stays silent. In PC mode the status pill shows a
computer icon: white = the PC answers, orange = results late, red = link lost (with sound); the
message counts the failed attempts. Everything ends by itself with the first new result. A
calibration interrupted this way starts again from scratch when results come back (the gap does
not count as a failed attempt). Log lines: `NESSUN RISULTATO`, `COLLEGAMENTO PERSO` (sound),
`RISULTATI DI NUOVO`.

## Model

The model file is **not included** in this repository. Export it from the trained
`best.pt` weights using Ultralytics:

```bash
yolo export model=best.pt format=litert nms=None imgsz=640   # ultralytics>=8.4.188
```

Copy the resulting `.tflite` file into `assets/models/` following the naming convention
`landing_<arch><imgsz>_v<version>.tflite` (for example `landing_n640_v2.tflite` for a
YOLO26n-seg model exported at 640), then set `kModelName` (file name without extension) and
`kModelSize` (the export `imgsz`) in `lib/config/constants.dart`.

For landscape and portrait sessions the app uses rectangular exports of the same weights
(`imgsz=480,640` → `landing_n640x480_<v>.tflite`, `imgsz=640,480` → `landing_n480x640_<v>.tflite`):
the camera frame is 4:3, so a square input wastes a quarter of the computation on letterbox
padding. The square model is used when the orientation is automatic.

The plugin copies the model into the app storage on first launch and reuses that copy as
long as the file name does not change, so every new model needs a new file name. Older
versions can stay in `assets/models/` as a fallback, but every file there is bundled into
the APK: keep only the active model and one backup.

## Local plugin copy

`packages/ultralytics_yolo` is a modified copy of the `ultralytics_yolo` 0.7.2 plugin, used as a
path dependency. The changes (mask class filter, frame-skipping before the bitmap conversion,
timing logs) are listed in `packages/ultralytics_yolo/LANDING_CHANGES.md`.

## License

This project is intended for personal use. The `ultralytics_yolo` plugin and the
Ultralytics library are distributed under the AGPL-3.0 license.
