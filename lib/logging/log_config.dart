// Livello del log (ridotto/completo), condiviso da tutta l'app.

/// Livello del log in uso, scelto nella schermata iniziale e cambiabile a metà sessione (⚙):
///   ridotto  → 1 riga RIEPILOGO ogni kSummaryPeriod + gli eventi (righe con ***)
///   completo → in più 3 righe per ogni frame e i tempi del plugin ("LandingTiming")
/// È una variabile "static": una sola per tutta l'app, come una variabile globale in C++.
class LogConfig {
  static bool full = false;
}
