import 'package:flutter_test/flutter_test.dart';

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/logic/result_watchdog.dart';

void main() {
  final t0 = DateTime(2026, 12, 15, 22);
  DateTime at(Duration d) => t0.add(d);
  const ms = Duration(milliseconds: 1);

  test('all\'avvio aspetta kNoResultStartGrace prima di avvisare', () {
    final w = ResultWatchdog(t0);
    expect(w.check(at(kNoResultStartGrace), active: true), isFalse);
    expect(w.check(at(kNoResultStartGrace + ms), active: true), isTrue);
    expect(w.missing, isTrue);
  });

  test('in azione avvisa dopo kNoResultTimeoutActive, a riposo dopo kNoResultTimeoutIdle', () {
    final w = ResultWatchdog(t0);
    w.resultArrived(t0);
    expect(w.check(at(kNoResultTimeoutActive), active: true), isFalse);
    expect(w.check(at(kNoResultTimeoutActive + ms), active: false), isFalse); // a riposo è presto
    expect(w.check(at(kNoResultTimeoutActive + ms), active: true), isTrue);

    final idle = ResultWatchdog(t0)..resultArrived(t0);
    expect(idle.check(at(kNoResultTimeoutIdle), active: false), isFalse);
    expect(idle.check(at(kNoResultTimeoutIdle + ms), active: false), isTrue);
  });

  test('l\'avviso comincia una volta sola e si chiude col primo risultato, con la durata del buco', () {
    final w = ResultWatchdog(t0)..resultArrived(t0);
    expect(w.check(at(const Duration(seconds: 1)), active: true), isTrue);
    expect(w.check(at(const Duration(seconds: 2)), active: true), isFalse); // già in corso
    expect(w.missing, isTrue);
    expect(w.resultArrived(at(const Duration(seconds: 3))), const Duration(seconds: 3));
    expect(w.missing, isFalse);
    expect(w.resultArrived(at(const Duration(seconds: 3, milliseconds: 40))), isNull); // risultato normale
  });

  test('restart rimette l\'attesa iniziale e chiude l\'avviso', () {
    final w = ResultWatchdog(t0)..resultArrived(t0);
    expect(w.check(at(const Duration(seconds: 1)), active: true), isTrue);
    final t1 = at(const Duration(seconds: 10));
    w.restart(t1);
    expect(w.missing, isFalse);
    expect(w.check(t1.add(const Duration(seconds: 1)), active: true), isFalse);
    expect(w.check(t1.add(kNoResultStartGrace + ms), active: true), isTrue);
  });
}
