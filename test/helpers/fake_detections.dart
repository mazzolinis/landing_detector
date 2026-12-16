// Rilevamenti finti per i test della logica: maschere sintetiche su una griglia 20x20
// (niente telefono, niente rete).
//
// Disegniamo rettangoli "pieni" come maschere:
//   - zona proibita: righe 10..19 (metà bassa dell'immagine)
//   - giocatore: un rettangolo alto 10 righe; i piedi sono le sue righe più basse.

import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/logic/frame_report.dart';
import 'package:landing_detector/logic/landing_logic.dart';
import 'package:landing_detector/logic/motion_monitor.dart';

const int w = 20;
const int h = 20;

/// Maschera w x h con valore 1 nel rettangolo [x0, x1] x [y0, y1] (estremi inclusi), 0 fuori.
/// [gw] e [gh] cambiano la griglia (es. 160x120 come il telefono) per i test sulle soglie.
List<List<double>> rectMask(int x0, int y0, int x1, int y1, {int gw = w, int gh = h}) => [
  for (var y = 0; y < gh; y++) [for (var x = 0; x < gw; x++) (x >= x0 && x <= x1 && y >= y0 && y <= y1) ? 1.0 : 0.0],
];

/// Come rectMask, ma con un "buco" rettangolare (es. un giocatore che copre la zona).
List<List<double>> rectWithHole(List<int> outer, List<int> hole) {
  final m = rectMask(outer[0], outer[1], outer[2], outer[3]);
  for (var y = hole[1]; y <= hole[3]; y++) {
    for (var x = hole[0]; x <= hole[2]; x++) {
      m[y][x] = 0;
    }
  }
  return m;
}

YOLOResult det(String cls, double conf, List<List<double>> mask) => YOLOResult(
  classIndex: 0,
  className: cls,
  confidence: conf,
  boundingBox: Rect.zero,
  normalizedBox: Rect.zero,
  mask: mask,
);

final zone = det('forbidden_area', 0.7, rectMask(0, 10, 19, 19));

/// Giocatore a terra con i piedi DENTRO la zona (righe 5..14, piedi alle righe 13..14).
final groundInZone = det('carrier_ground', 0.4, rectMask(8, 5, 11, 14));

/// Logica con una zona già attiva (salta la calibrazione): per i test sui piedi.
/// La griglia è quella della maschera della zona.
LandingLogic activeLogic([YOLOResult? zoneDet]) {
  final mask = (zoneDet ?? zone).mask!;
  final gh = mask.length;
  final gw = mask[0].length;
  final cells = Uint8List(gw * gh);
  for (var y = 0; y < gh; y++) {
    for (var x = 0; x < gw; x++) {
      if (mask[y][x] > 0) cells[y * gw + x] = 1;
    }
  }
  return LandingLogic()..setZone(cells, gw, gh); // ".." = chiama setZone e restituisce l'oggetto
}

/// Simula la calibrazione: un frame ogni 125 ms (8 analisi/s) per 3 s + 1 frame finale.
/// [frameAt] dà i rilevamenti del frame i-esimo.
List<FrameReport> calibrate(LandingLogic logic, List<YOLOResult> Function(int i) frameAt) {
  final t0 = DateTime(2026, 1, 1, 12);
  final n = kCalibDuration.inMilliseconds ~/ 125; // "~/" = divisione intera
  return [for (var i = 0; i <= n; i++) logic.process(frameAt(i), now: t0.add(Duration(milliseconds: 125 * i)))];
}

/// Manda al MotionMonitor campioni a 50 Hz per [dur], a partire da [t0]; [w] dà ω (rad/s)
/// in funzione del tempo in secondi dall'inizio. Restituisce l'istante dopo l'ultimo campione.
DateTime feedGyro(MotionMonitor m, DateTime t0, Duration dur, (double, double, double) Function(double s) w) {
  const step = Duration(milliseconds: 20);
  var t = t0;
  for (var i = 0; i * 20 < dur.inMilliseconds; i++) {
    final (x, y, z) = w(i * 0.02);
    m.addGyro(x, y, z, t);
    t = t.add(step);
  }
  return t;
}
