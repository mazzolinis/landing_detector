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
    expect(text, isNot(contains('andata ')), reason: 'server senza tempi: niente andata e ritorno separati');
    expect(text, endsWith('Wi-Fi non collegato a un router (senza bassa latenza)'));
  });

  test('Wi-Fi, andata e ritorno, frame lenti', () {
    final text = describeRemote({
      'connected': true,
      'address': '192.168.1.20:5005',
      'answersPerS': 13.0,
      'outMs': 30.04,
      'outMaxMs': 980.4,
      'backMs': 8.0,
      'backMaxMs': 12.0,
      'wifiRssi': -58,
      'wifiLinkMbps': 866,
      'wifiTxMbps': 780,
      'wifiRxMbps': 866,
      'wifiMhz': 5180,
      'wifiLock': true,
      'slow': 2,
      'slowWorstMs': 1032.2,
      'slowOutMs': 990.0,
      'slowPcMs': 30.4,
      'slowBackMs': 11.8,
    });
    expect(text, contains('andata-ritorno 0.0 ms (max 0) | andata 30.0 ms (max 980), ritorno 8.0 ms (max 12) |'));
    expect(text, contains('Wi-Fi -58 dBm, 5 GHz, invio 780 / ricezione 866 Mbit/s, bassa latenza'));
    expect(text, endsWith('2 LENTI (> 300 ms), il peggiore 1032 ms = andata 990 + PC 30 + ritorno 12 ms'));
  });

  test('Wi-Fi a 2.4 GHz senza velocità separate, lento senza tempi del server', () {
    final text = describeRemote({
      'connected': true,
      'wifiRssi': -72,
      'wifiLinkMbps': 72,
      'wifiMhz': 2437,
      'wifiLock': false,
      'slow': 1,
      'slowWorstMs': 450.0,
    });
    expect(text, contains('Wi-Fi -72 dBm, 2.4 GHz, 72 Mbit/s, senza bassa latenza'));
    expect(text, endsWith('1 LENTI (> 300 ms), il peggiore 450 ms'));
  });

  test('scollegato, con disconnessioni e chiavi mancanti', () {
    final text = describeRemote({'connected': false, 'address': '192.168.1.20:5005', 'disconnections': 1});
    expect(text, startsWith('PC 192.168.1.20:5005 NON COLLEGATO | 0.0 risposte/s (1 disconnessioni)'));
  });
}
