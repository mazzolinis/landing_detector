// Esito dell'analisi di un frame.

import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/logic/zone_state.dart';

/// Esito dell'analisi di un frame: serve per il log, per lo schermo e per i test.
class FrameReport {
  final YOLOResult? carrier; // portatore scelto (il più sicuro), null se nessuno
  final bool ballSeen; // la rete ha visto la palla: serve solo al ritmo di analisi, non al fallo
  final int feetCells; // celle dei piedi del portatore (0 se non è carrier_ground)
  final int feetInZone; // di queste, quante sono nella zona proibita
  final int feetTop; // prima riga della fascia dei piedi (-1 se non calcolata): serve all'overlay
  final ZoneState zoneState; // stato della zona dopo questo frame
  final String zoneText; // descrizione della zona per log e schermo
  final bool zoneSeen; // la rete ha visto forbidden_area in QUESTO frame (diagnostica)
  final bool still; // telefono fermo (dal giroscopio)
  final bool landing; // questo frame conta come landing
  final int score; // punteggio mobile dopo questo frame
  final bool alarm; // l'allarme deve suonare ADESSO

  const FrameReport({
    required this.carrier,
    required this.ballSeen,
    required this.feetCells,
    required this.feetInZone,
    required this.feetTop,
    required this.zoneState,
    required this.zoneText,
    required this.zoneSeen,
    required this.still,
    required this.landing,
    required this.score,
    required this.alarm,
  });

  /// C'è gioco in vista (un portatore o anche solo la palla) → analisi al ritmo massimo. La palla
  /// conta perché durante un passaggio non c'è nessun portatore, ma ne arriva uno subito dopo.
  bool get playInSight => carrier != null || ballSeen;

  /// Percentuale dei piedi nella zona (0..100).
  int get feetPercent => feetCells == 0 ? 0 : (100 * feetInZone / feetCells).round();

  /// Riga di log, es.:
  /// "carrier_ground 0.31 | piedi 6/24 (25%) nella zona | zona attiva 700 celle (rete: vista) | punteggio 2 (allarme a 3)"
  String describe() {
    final c = carrier;
    final who = c == null ? 'nessun portatore' : '${c.className} ${c.confidence.toStringAsFixed(2)}';
    final feet = c?.className == 'carrier_ground' && zoneState == ZoneState.active
        ? 'piedi $feetInZone/$feetCells ($feetPercent%) nella zona${landing ? ' → LANDING' : ''}'
        : '-';
    return '$who | $feet | $zoneText${still ? '' : ' | IN MOVIMENTO'}'
        ' | punteggio $score (allarme a $kScoreThreshold)${alarm ? ' | *** ALLARME ***' : ''}';
  }
}
