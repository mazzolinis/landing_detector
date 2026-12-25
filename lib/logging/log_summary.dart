// Riepilogo periodico (log raggruppato per i test lunghi) e testo dello stato termico.

import 'dart:math' as math;

import 'package:landing_detector/logic/frame_report.dart';

/// Accumula i dati dei frame e li riassume in una riga, poi si azzera.
class LogSummary {
  int _frames = 0, _ground = 0, _jump = 0, _landing = 0, _alarms = 0;
  int _ball = 0; // frame con la palla vista: tiene il ritmo pieno anche senza portatore (playInSight)
  int _timed = 0; // frame di cui si conoscono i tempi (arrivano in una callback separata)
  double _netSum = 0, _totalSum = 0, _totalMax = 0;
  double _gyroMax = 0, _accelMax = 0;

  void addFrame(FrameReport r, {required double gyro, required double accel}) {
    _frames++;
    if (r.carrier?.className == 'carrier_ground') _ground++;
    if (r.carrier?.className == 'carrier_jump') _jump++;
    if (r.ballSeen) _ball++;
    if (r.landing) _landing++;
    if (r.alarm) _alarms++;
    _gyroMax = math.max(_gyroMax, gyro);
    _accelMax = math.max(_accelMax, accel);
  }

  void addTiming(double netMs, double totalMs) {
    _timed++;
    _netSum += netMs;
    _totalSum += totalMs;
    _totalMax = math.max(_totalMax, totalMs);
  }

  /// Riga di riepilogo dei frame raccolti in [window]; [uptime] = tempo dall'avvio dell'app.
  String flush({required Duration window, required Duration uptime}) {
    String f(double v, [int d = 0]) => v.toStringAsFixed(d);
    final minutes = uptime.inMinutes.toString().padLeft(2, '0');
    final seconds = (uptime.inSeconds % 60).toString().padLeft(2, '0');
    final sec = window.inMilliseconds / 1000;
    final times = _timed == 0
        ? 'tempi -'
        : 'rete ${f(_netSum / _timed)} ms, totale ${f(_totalSum / _timed)} ms (max ${f(_totalMax)})';
    final text =
        '$minutes:$seconds | $_frames frame (${f(sec > 0 ? _frames / sec : 0, 1)}/s) | $times | '
        'ground $_ground, jump $_jump, nessuno ${_frames - _ground - _jump}, palla $_ball | '
        'landing $_landing, allarmi $_alarms | gyro max ${f(_gyroMax, 2)}, acc max ${f(_accelMax, 1)}';
    _frames = _ground = _jump = _landing = _alarms = _ball = _timed = 0;
    _netSum = _totalSum = _totalMax = _gyroMax = _accelMax = 0;
    return text;
  }
}

/// Testo dello stato termico restituito dal plugin (null = non disponibile).
/// Le app non possono leggere le temperature di CPU e GPU: si vedono quella della batteria, lo
/// stato termico di Android (da 1 in su il sistema può limitare la velocità) e il "margine"
/// (1.00 = soglia della limitazione pesante).
String describeThermal(Map<dynamic, dynamic>? info) {
  if (info == null || info.isEmpty) return 'temperatura n/d';
  const names = ['normale', 'leggero', 'moderato', 'severo', 'critico', 'emergenza', 'spegnimento'];
  final battery = info['batteryC'];
  final status = info['thermalStatus'];
  final headroom = info['thermalHeadroom'];
  return [
    if (battery is num) 'batteria ${battery.toStringAsFixed(1)} °C',
    if (status is int) 'termico $status${status >= 0 && status < names.length ? ' (${names[status]})' : ''}',
    if (headroom is num) 'margine ${headroom.toStringAsFixed(2)}',
  ].join(', ');
}
