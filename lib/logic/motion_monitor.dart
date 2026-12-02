// Movimento del telefono dall'IMU (giroscopio + accelerometro lineare). Dart puro: si prova
// con `flutter test` senza telefono.

import 'dart:collection'; // ListQueue: coda a doppia estremità, come std::deque
import 'dart:math' as math; // min, max, sqrt (come <algorithm> e <cmath> in C++)

import 'package:landing_detector/config/constants.dart';

/// Dice se il telefono è fermo e se, dopo un movimento, la camera è rimasta ruotata.
///
/// Il giroscopio misura la velocità angolare ω (rad/s attorno agli assi x, y, z del telefono).
///  - Velocità: |ω| di ogni campione, senza integrare.
///  - Angolo su una finestra breve: somma di ω·dt sugli ultimi kStillTime (per angoli piccoli
///    la rotazione è circa il vettore ∫ω dt). Si integra solo per 1 s, o per la durata di un
///    movimento: con il bias del giroscopio calibrato di Android (< 0.005 rad/s) l'errore resta
///    sotto ~0.3°, quindi niente deriva. A differenza della gravità (accelerometro), così si
///    vede anche la rotazione attorno all'asse verticale (camera che "panoramica").
class MotionMonitor {
  DateTime? _firstSampleAt; // null = nessun campione ricevuto (niente giroscopio, o test)
  DateTime? _lastMovingAt; // ultimo campione "in movimento"
  DateTime? _prevT; // istante del campione precedente (per dt)
  double _peakGyro = 0; // |ω| massimo dall'ultima lettura (per il log)
  double _peakAccel = 0; // |a| massima dall'ultima lettura (per il log)

  // Finestra degli ultimi kStillTime: contributi ω·dt di ogni campione e loro somma.
  final ListQueue<(DateTime, double, double, double)> _window = ListQueue();
  double _wx = 0, _wy = 0, _wz = 0;

  // Episodio di movimento in corso: rotazione accumulata dall'inizio del movimento e picchi.
  bool _inEpisode = false;
  double _ex = 0, _ey = 0, _ez = 0;
  double _epPeakGyro = 0, _epPeakAccel = 0;

  static const double _degToRad = math.pi / 180;

  /// Angolo ruotato nell'ultimo kStillTime, in gradi (per il log).
  double get windowAngleDeg => _norm(_wx, _wy, _wz) / _degToRad;

  /// Nuovo campione del giroscopio, con il suo istante [t].
  void addGyro(double x, double y, double z, DateTime t) {
    _firstSampleAt ??= t;
    final rate = _norm(x, y, z);
    if (rate > _peakGyro) _peakGyro = rate;

    // Integrazione (rettangoli): dt dal campione precedente, limitato se c'è stato un buco.
    final prev = _prevT;
    _prevT = t;
    var dt = prev == null ? 0.0 : t.difference(prev).inMicroseconds / 1e6;
    dt = dt.clamp(0.0, 0.05);
    final dx = x * dt, dy = y * dt, dz = z * dt;
    _window.addLast((t, dx, dy, dz));
    _wx += dx;
    _wy += dy;
    _wz += dz;
    // Toglie dalla finestra i campioni più vecchi di kStillTime.
    while (_window.isNotEmpty && t.difference(_window.first.$1) > kStillTime) {
      final (_, ox, oy, oz) = _window.removeFirst();
      _wx -= ox;
      _wy -= oy;
      _wz -= oz;
    }

    final moving = rate >= kStillGyroRate || windowAngleDeg >= kStillAngleDeg;
    if (moving) _markMoving(t, alreadyCounted: (dx, dy, dz));
    if (_inEpisode) {
      _ex += dx;
      _ey += dy;
      _ez += dz;
      if (rate > _epPeakGyro) _epPeakGyro = rate;
    }
  }

  /// Nuovo campione dell'accelerometro "lineare" (m/s², gravità già tolta da Android).
  /// Serve solo a vedere i movimenti forti, comprese le traslazioni che il giroscopio non vede.
  void addAccel(double x, double y, double z, DateTime t) {
    _firstSampleAt ??= t;
    final a = _norm(x, y, z);
    if (a > _peakAccel) _peakAccel = a;
    if (a >= kStrongAccel) _markMoving(t);
    if (_inEpisode && a > _epPeakAccel) _epPeakAccel = a;
  }

  /// Segna un campione "in movimento"; se non c'era un episodio in corso, lo inizia partendo
  /// dall'angolo già nella finestra (l'inizio di un movimento lento, prima che superasse la
  /// soglia). [alreadyCounted] = contributo del campione corrente, sommato subito dopo.
  void _markMoving(DateTime t, {(double, double, double) alreadyCounted = (0, 0, 0)}) {
    _lastMovingAt = t;
    if (_inEpisode) return;
    _inEpisode = true;
    final (dx, dy, dz) = alreadyCounted;
    _ex = _wx - dx;
    _ey = _wy - dy;
    _ez = _wz - dz;
    _epPeakGyro = 0;
    _epPeakAccel = 0;
  }

  /// Telefono fermo da almeno kStillTime. Senza giroscopio si considera sempre fermo
  /// (meglio non bloccare l'app che bloccarla per sempre).
  bool isStill(DateTime now) {
    final first = _firstSampleAt;
    if (first == null) return true;
    return now.difference(_lastMovingAt ?? first) >= kStillTime;
  }

  /// Da chiamare a ogni frame. Se un movimento è appena finito (telefono di nuovo fermo),
  /// ne restituisce il riassunto; altrimenti null.
  /// Il risultato è un "record con nomi": come una struct anonima, si legge con r.angleDeg ecc.
  ({double angleDeg, double peakGyro, double peakAccel, bool cameraMoved})? takeFinishedMovement(DateTime now) {
    if (!_inEpisode || !isStill(now)) return null;
    _inEpisode = false;
    final angle = _norm(_ex, _ey, _ez) / _degToRad;
    return (
      angleDeg: angle,
      peakGyro: _epPeakGyro,
      peakAccel: _epPeakAccel,
      cameraMoved: angle >= kMovedAngleDeg || _epPeakGyro >= kStrongGyroRate || _epPeakAccel >= kStrongAccel,
    );
  }

  /// Picchi di |ω| (rad/s) e |a| (m/s²) dall'ultima chiamata (poi si azzerano): per il log.
  ({double gyro, double accel}) takePeaks() {
    final p = (gyro: _peakGyro, accel: _peakAccel);
    _peakGyro = 0;
    _peakAccel = 0;
    return p;
  }

  static double _norm(double x, double y, double z) => math.sqrt(x * x + y * y + z * z);
}
