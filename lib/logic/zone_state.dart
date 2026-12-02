// Stati della zona proibita.

/// Stato della zona proibita usata dalla logica.
/// Un "enum" Dart è come una enum class in C++.
enum ZoneState {
  calibrating, // si raccolgono le maschere della rete
  proposal, // calibrazione finita: zona proposta, aspetta la conferma dell'utente
  active, // zona di riferimento fissa: si rilevano i landing
  gaveUp, // zona mai trovata: analisi ferma (camera spenta) finché l'utente non riprova
  editing, // l'utente disegna/corregge la zona a mano: rilevamento in pausa
}
