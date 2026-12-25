// Controllo dei risultati: si accorge quando la rete smette di rispondere.
//
// In modalità PC, se il PC si scollega o non risponde, il plugin non manda più risultati a Dart;
// lo stesso succede in modalità telefono se la camera si ferma. Senza questo controllo la logica
// semplicemente non riceve frame: nessun allarme, e nessuno se ne accorge.
// Funziona come un watchdog di un sistema di controllo: chi riceve i risultati chiama
// resultArrived(), un timer chiama check() più volte al secondo.
// Due livelli: "missing" (mancano i risultati: bordo e messaggio, subito) e "lost" (collegamento perso
// davvero: in più il suono). Così un ritardo breve del Wi-Fi si vede ma non suona.
// Dart puro (niente timer qui dentro): il tempo arriva da fuori, così si prova con flutter test.

import 'package:landing_detector/config/constants.dart';

class ResultWatchdog {
  DateTime _armedAt; // inizio del controllo (avvio, ritorno dal background, ripresa)
  DateTime? _lastResult; // ultimo risultato arrivato (null = nessuno dall'inizio del controllo)
  bool _missing = false;
  bool _lost = false;

  ResultWatchdog(DateTime now) : _armedAt = now;

  /// true mentre i risultati mancano (avviso in corso).
  bool get missing => _missing;

  /// true quando, oltre a mancare i risultati, il collegamento è perso davvero (suono di avviso).
  bool get lost => _lost;

  /// Da quanto non arriva un risultato (o da quanto è partito il controllo, se non ne è arrivato
  /// nessuno).
  Duration silence(DateTime now) => now.difference(_lastResult ?? _armedAt);

  /// Ricomincia da zero: avvio, ritorno dal background, ripresa dopo "analisi ferma". Vale di nuovo
  /// l'attesa iniziale (kNoResultStartGrace).
  void restart(DateTime now) {
    _armedAt = now;
    _lastResult = null;
    _missing = false;
    _lost = false;
  }

  /// È arrivato un risultato. Se era in corso un avviso lo chiude e restituisce quanto è durato il
  /// buco; altrimenti null.
  Duration? resultArrived(DateTime now) {
    final gap = _missing ? silence(now) : null;
    _lastResult = now;
    _missing = false;
    _lost = false;
    return gap;
  }

  /// Da chiamare spesso (es. ogni 100 ms). [active] = modalità azione (analisi senza limite di
  /// frequenza): lì i risultati arrivano molto più spesso, quindi il limite è più corto.
  /// Restituisce true solo nell'istante in cui l'avviso comincia.
  bool check(DateTime now, {required bool active}) {
    if (_missing) return false;
    final limit = _lastResult == null
        ? kNoResultStartGrace
        : active
        ? kNoResultTimeoutActive
        : kNoResultTimeoutIdle;
    if (silence(now) <= limit) return false;
    _missing = true;
    return true;
  }

  /// Da chiamare con check(), mentre i risultati mancano. [pc] = rete sul PC; [failedAttempts] =
  /// tentativi di riconnessione falliti di fila, letti dal plugin (vedi kPcFailedAttemptsForSound).
  /// Restituisce true solo nell'istante in cui il collegamento diventa "perso" (comincia il suono).
  bool checkLost(DateTime now, {required bool pc, required int failedAttempts}) {
    if (!_missing || _lost) return false;
    final s = silence(now);
    final lostNow = pc
        ? failedAttempts >= kPcFailedAttemptsForSound || s >= kNoResultSoundAfterPc
        : s >= kNoResultSoundAfter;
    if (!lostNow) return false;
    _lost = true;
    return true;
  }
}
