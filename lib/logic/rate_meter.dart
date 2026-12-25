// Ritmo reale di analisi (risultati al secondo), mostrato nella pillola e nel log completo.
// Media mobile esponenziale di 1 / (tempo tra due risultati). Quando i risultati smettono di
// arrivare (PC che non risponde, analisi ferma, app in background) va azzerata con reset():
// altrimenti la media resta ferma all'ultimo valore (es. 30/s) anche se non si analizza nulla.

class RateMeter {
  /// Peso del campione nuovo nella media (0.2 = circa gli ultimi 5 risultati).
  static const double _alpha = 0.2;

  DateTime? _last; // ultimo risultato (null = nessuno dopo l'azzeramento)
  double _hz = 0;

  /// Risultati al secondo (0 finché non ne sono arrivati due dopo l'azzeramento).
  double get hz => _hz;

  /// Un risultato è arrivato ora.
  void tick(DateTime now) {
    final last = _last;
    _last = now;
    if (last == null) return;
    final dtMs = now.difference(last).inMilliseconds;
    if (dtMs <= 0) return;
    final sample = 1000 / dtMs;
    // Dopo un azzeramento si parte dal primo campione, non da 0: niente risalita lenta.
    _hz = _hz == 0 ? sample : (1 - _alpha) * _hz + _alpha * sample;
  }

  /// Non arrivano più risultati: ritmo 0, e il buco non conta come intervallo tra due risultati.
  void reset() {
    _last = null;
    _hz = 0;
  }
}
