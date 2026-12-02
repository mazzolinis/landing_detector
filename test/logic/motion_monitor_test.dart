// Test del MotionMonitor (giroscopio e accelerometro) con campioni sintetici.

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/logic/motion_monitor.dart';

import '../helpers/fake_detections.dart';

void main() {
  // ------------------------------------------------------------------------------------------
  // Giroscopio
  // ------------------------------------------------------------------------------------------

  test('MotionMonitor: senza campioni (niente giroscopio) il telefono è fermo', () {
    expect(MotionMonitor().isStill(DateTime.now()), isTrue);
  });

  test('MotionMonitor: tremolio della mano → fermo', () {
    final m = MotionMonitor();
    final t0 = DateTime(2026, 1, 1, 12);
    // Oscillazione ±0.05 rad/s a 8 Hz (sotto kStillGyroRate): avanti e indietro, si annulla.
    final t = feedGyro(m, t0, const Duration(seconds: 3), (s) => (0.05 * math.sin(2 * math.pi * 8 * s), 0, 0));
    expect(m.isStill(t), isTrue);
    expect(m.windowAngleDeg, lessThan(0.2));
  });

  test('MotionMonitor: movimento lento sotto la soglia di velocità → NON fermo', () {
    final m = MotionMonitor();
    final t0 = DateTime(2026, 1, 1, 12);
    // 0.03 rad/s costanti (≈1.7°/s): nessun campione supera kStillGyroRate, ma l'angolo sì.
    final t = feedGyro(m, t0, const Duration(seconds: 3), (_) => (0, 0.03, 0));
    expect(m.isStill(t), isFalse);
    expect(m.windowAngleDeg, greaterThan(kStillAngleDeg));
  });

  test('MotionMonitor: urto (avanti e indietro) → vibrazione, camera non ruotata', () {
    final m = MotionMonitor();
    final t0 = DateTime(2026, 1, 1, 12);
    var t = feedGyro(m, t0, const Duration(seconds: 2), (_) => (0, 0, 0));
    // +0.5 rad/s per 100 ms poi −0.5 rad/s per 100 ms: torna dov'era.
    t = feedGyro(m, t, const Duration(milliseconds: 200), (s) => (s < 0.1 ? 0.5 : -0.5, 0, 0));
    expect(m.isStill(t), isFalse);
    expect(m.takeFinishedMovement(t), isNull); // movimento non ancora finito
    t = feedGyro(m, t, const Duration(seconds: 3), (_) => (0, 0, 0));
    final mov = m.takeFinishedMovement(t);
    expect(mov, isNotNull);
    expect(mov!.angleDeg, lessThan(kMovedAngleDeg));
    expect(mov.cameraMoved, isFalse);
    expect(m.takeFinishedMovement(t), isNull); // l'episodio viene riportato una volta sola
  });

  test('MotionMonitor: scossone forte che torna al punto di partenza → ricalibrare', () {
    final m = MotionMonitor();
    final t0 = DateTime(2026, 1, 1, 12);
    var t = feedGyro(m, t0, const Duration(seconds: 2), (_) => (0, 0, 0));
    // ±4 rad/s per 320 ms (come in zone_calib_4): angolo netto quasi nullo ma movimento forte.
    // 8 campioni a +4 e 8 a −4 (50 Hz): il telefono torna esattamente al punto di partenza.
    t = feedGyro(m, t, const Duration(milliseconds: 320), (s) => (s < 0.155 ? 4.0 : -4.0, 0, 0));
    t = feedGyro(m, t, const Duration(seconds: 3), (_) => (0, 0, 0));
    final mov = m.takeFinishedMovement(t)!; // "!" = sono sicuro che non è null
    expect(mov.angleDeg, lessThan(kMovedAngleDeg));
    expect(mov.peakGyro, greaterThanOrEqualTo(kStrongGyroRate));
    expect(mov.cameraMoved, isTrue);
  });

  test('MotionMonitor: accelerazione forte senza rotazione (traslazione) → ricalibrare', () {
    final m = MotionMonitor();
    final t0 = DateTime(2026, 1, 1, 12);
    var t = feedGyro(m, t0, const Duration(seconds: 2), (_) => (0, 0, 0));
    m.addAccel(5.0, 0, 0, t); // spinta laterale: 5 m/s², il giroscopio non vede nulla
    expect(m.isStill(t), isFalse);
    t = feedGyro(m, t, const Duration(seconds: 2), (_) => (0, 0, 0));
    final mov = m.takeFinishedMovement(t)!;
    expect(mov.angleDeg, lessThan(0.1));
    expect(mov.peakAccel, 5.0);
    expect(mov.cameraMoved, isTrue);
  });

  test('MotionMonitor: spostamento vero → camera ruotata', () {
    final m = MotionMonitor();
    final t0 = DateTime(2026, 1, 1, 12);
    var t = feedGyro(m, t0, const Duration(seconds: 2), (_) => (0, 0, 0));
    // Panoramica lenta: 0.1 rad/s per 2 s ≈ 11.5° attorno all'asse y.
    t = feedGyro(m, t, const Duration(seconds: 2), (_) => (0, 0.1, 0));
    t = feedGyro(m, t, const Duration(seconds: 3), (_) => (0, 0, 0));
    expect(m.isStill(t), isTrue);
    final mov = m.takeFinishedMovement(t)!;
    expect(mov.angleDeg, closeTo(11.5, 0.5));
    expect(mov.cameraMoved, isTrue);
    expect(m.takePeaks().gyro, closeTo(0.1, 1e-9));
  });
}
