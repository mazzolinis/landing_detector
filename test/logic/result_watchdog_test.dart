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

  // ------------------------------------------------------------------------------------------
  // Secondo livello: collegamento perso (suono)
  // ------------------------------------------------------------------------------------------

  test('rete sul PC: un ritardo breve avvisa senza suono, i tentativi falliti fanno suonare', () {
    final w = ResultWatchdog(t0)..resultArrived(t0);
    final t = at(kNoResultTimeoutActive + ms);
    expect(w.checkLost(t, pc: true, failedAttempts: 9), isFalse); // l'avviso non è ancora cominciato
    expect(w.check(t, active: true), isTrue);
    expect(w.checkLost(t, pc: true, failedAttempts: 0), isFalse); // ritardo: bordo sì, suono no
    expect(w.checkLost(t, pc: true, failedAttempts: kPcFailedAttemptsForSound - 1), isFalse);
    expect(w.lost, isFalse);
    expect(w.checkLost(t, pc: true, failedAttempts: kPcFailedAttemptsForSound), isTrue);
    expect(w.lost, isTrue);
    expect(w.checkLost(t, pc: true, failedAttempts: kPcFailedAttemptsForSound + 1), isFalse); // una volta sola
    w.resultArrived(at(const Duration(seconds: 3)));
    expect(w.lost, isFalse);
    expect(w.missing, isFalse);
  });

  test('rete sul PC senza tentativi da contare (camera ferma): suona dopo kNoResultSoundAfterPc', () {
    final w = ResultWatchdog(t0)..resultArrived(t0);
    expect(w.check(at(const Duration(seconds: 1)), active: true), isTrue);
    expect(w.checkLost(at(kNoResultSoundAfterPc - ms), pc: true, failedAttempts: 0), isFalse);
    expect(w.checkLost(at(kNoResultSoundAfterPc), pc: true, failedAttempts: 0), isTrue);
  });

  test('rete sul telefono: suona dopo kNoResultSoundAfter senza risultati', () {
    final w = ResultWatchdog(t0)..resultArrived(t0);
    expect(w.check(at(kNoResultTimeoutActive + ms), active: true), isTrue);
    expect(w.checkLost(at(kNoResultSoundAfter - ms), pc: false, failedAttempts: 0), isFalse);
    expect(w.checkLost(at(kNoResultSoundAfter), pc: false, failedAttempts: 0), isTrue);
  });

  test('restart chiude anche il collegamento perso', () {
    final w = ResultWatchdog(t0)..resultArrived(t0);
    w.check(at(const Duration(seconds: 1)), active: true);
    w.checkLost(at(const Duration(seconds: 1)), pc: true, failedAttempts: kPcFailedAttemptsForSound);
    w.restart(at(const Duration(seconds: 2)));
    expect(w.lost, isFalse);
  });
}
