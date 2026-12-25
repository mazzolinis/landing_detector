// Test del riepilogo periodico del log e del testo dello stato termico.

import 'package:flutter_test/flutter_test.dart';

import 'package:landing_detector/logging/log_summary.dart';

import '../helpers/fake_detections.dart';

void main() {
  // ------------------------------------------------------------------------------------------
  // Riepilogo
  // ------------------------------------------------------------------------------------------

  test('riepilogo: conta, media e si azzera', () {
    final logic = activeLogic();
    final summary = LogSummary();
    for (var i = 0; i < 4; i++) {
      summary.addFrame(logic.process([groundInZone]), gyro: 0.01 * i, accel: 0.5);
      summary.addTiming(30, 40.0 + i);
    }
    // La palla da sola: frame senza portatore, ma contato in "palla".
    summary.addFrame(logic.process([det('ball', 0.3, rectMask(0, 0, 1, 1))]), gyro: 0, accel: 0);
    final text = summary.flush(window: const Duration(seconds: 2), uptime: const Duration(seconds: 75));
    expect(text, startsWith('01:15 | 5 frame (2.5/s)'));
    expect(text, contains('totale 42 ms (max 43)'));
    expect(text, contains('ground 4, jump 0, nessuno 1, palla 1 | landing 4, allarmi 1'));
    expect(text, contains('gyro max 0.03'));
    expect(
      summary.flush(window: const Duration(seconds: 2), uptime: Duration.zero),
      contains('0 frame (0.0/s) | tempi -'),
    );
  });

  test('stato termico: testo leggibile anche con dati mancanti', () {
    expect(
      describeThermal({'batteryC': 34.25, 'thermalStatus': 1, 'thermalHeadroom': 0.7}),
      'batteria 34.3 °C, termico 1 (leggero), margine 0.70',
    );
    expect(describeThermal({'batteryC': 30.0}), 'batteria 30.0 °C');
    expect(describeThermal(null), 'temperatura n/d');
  });
}
