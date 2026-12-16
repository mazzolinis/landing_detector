// Test del testo delle statistiche del collegamento con il PC.

import 'package:flutter_test/flutter_test.dart';

import 'package:landing_detector/remote/remote_stats.dart';

void main() {
  test('nessun dato', () {
    expect(describeRemote(null), 'PC: nessun dato');
  });

  test('collegato, senza problemi', () {
    final text = describeRemote({
      'connected': true,
      'address': '127.0.0.1:5005',
      'answersPerS': 24.96,
      'skipped': 0,
      'disconnections': 0,
      'jpegMs': 12.34,
      'jpegKB': 130.6,
      'sendMs': 1.0,
      'mbitPerS': 26.1,
      'rttMs': 55.0,
      'rttMaxMs': 80.4,
      'latencyMs': 70.0,
      'latencyMaxMs': 95.0,
      'pcDecodeMs': 3.0,
      'pcNetMs': 25.0,
      'pcPostMs': 1.0,
    });
    expect(text, startsWith('PC 127.0.0.1:5005 collegato | 25.0 risposte/s | JPEG 12.3 ms 131 KB'));
    expect(text, contains('andata-ritorno 55.0 ms (max 80)'));
    expect(text, contains('sul PC: decod 3.0 rete 25.0 post 1.0 ms'));
    expect(text, isNot(contains('saltati')));
  });

  test('scollegato, con disconnessioni e chiavi mancanti', () {
    final text = describeRemote({'connected': false, 'address': '192.168.1.20:5005', 'disconnections': 1});
    expect(text, startsWith('PC 192.168.1.20:5005 NON COLLEGATO | 0.0 risposte/s (1 disconnessioni)'));
  });
}
