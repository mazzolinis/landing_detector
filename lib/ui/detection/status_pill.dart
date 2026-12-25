// Pillola di stato in alto a sinistra e, in Test, il pannello dei dettagli che si apre toccandola.

import 'package:material_ui/material_ui.dart';

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/logic/frame_report.dart';
import 'package:landing_detector/logic/zone_state.dart';
import 'package:landing_detector/ui/detection/detection_controller.dart';

/// Pillola: pallino colorato + stato della zona; in Test anche ritmo e temperatura. Con la rete sul
/// PC, un'icona del computer col colore del collegamento (vedi [pcLinkColor]).
/// In Test toccandola si apre/chiude il pannello dei dettagli.
///
/// È uno StatefulWidget perché "dettagli aperti sì/no" riguarda solo la grafica: lo stato vive
/// qui, non nel controller.
class StatusArea extends StatefulWidget {
  final DetectionController controller;
  final bool isTest;

  const StatusArea({super.key, required this.controller, required this.isTest});

  @override
  State<StatusArea> createState() => _StatusAreaState();
}

class _StatusAreaState extends State<StatusArea> {
  bool _showDetails = false; // pannello dettagli aperto (toccando la pillola, solo in Test)

  /// Etichetta e colore dello stato della zona, per la pillola.
  static (String, Color) _zoneLabel(ZoneState state) => switch (state) {
    ZoneState.active => ('ZONA ATTIVA', Colors.greenAccent),
    ZoneState.calibrating => ('CALIBRAZIONE', Colors.yellow),
    ZoneState.proposal => ('ZONA DA CONFERMARE', Colors.yellow),
    ZoneState.editing => ('DISEGNO ZONA', Colors.lightGreenAccent),
    ZoneState.gaveUp => ('ANALISI FERMA', Colors.grey),
  };

  /// Colore dell'icona del PC: bianco = risponde, arancione = risultati in ritardo (avviso senza
  /// suono), rosso = collegamento perso (avviso con suono).
  static Color pcLinkColor(DetectionController c) => c.connectionLost
      ? Colors.redAccent
      : c.noResults
      ? Colors.orange
      : Colors.white70;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final isTest = widget.isTest;
    final report = c.report;
    final zoneState = c.logic.zoneState;
    final (label, color) = _zoneLabel(zoneState); // "record": due valori restituiti insieme
    final battery = c.thermalInfo?['batteryC'];
    final parts = [
      label,
      if (isTest) '${c.measuredHz.toStringAsFixed(0)}/s',
      if (battery is num && (isTest || c.phoneHot)) '${battery.toStringAsFixed(0)}°C',
      if (c.phoneHot) 'CALDO',
      if (report != null && !report.still && zoneState != ZoneState.editing) 'in movimento',
      if (zoneState == ZoneState.editing) ...[
        '${c.logic.displayZoneCells} celle',
        switch (c.tool) {
          BrushTool.trace => 'traccia il bordo',
          BrushTool.add => 'aggiungi',
          BrushTool.erase => 'cancella',
        },
      ],
    ];
    final landingNow = report?.landing ?? false;
    final pill = GestureDetector(
      onTap: isTest ? () => setState(() => _showDetails = !_showDetails) : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: landingNow ? Colors.red.withValues(alpha: 0.8) : Colors.black54,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.circle, size: 12, color: color),
            const SizedBox(width: 8),
            if (c.settings.usePc) ...[
              Icon(Icons.computer, size: 16, color: pcLinkColor(c)),
              const SizedBox(width: 6),
            ],
            // Flexible: se il testo è più largo dello spazio va a capo invece di uscire dallo schermo.
            Flexible(
              child: Text(parts.join(' · '), style: const TextStyle(color: Colors.white, fontSize: 14)),
            ),
            if (isTest) ...[
              const SizedBox(width: 4),
              Icon(_showDetails ? Icons.expand_less : Icons.expand_more, size: 18, color: Colors.white70),
            ],
          ],
        ),
      ),
    );
    if (!(_showDetails && isTest)) return Align(alignment: Alignment.topLeft, child: pill);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        pill,
        const SizedBox(height: 6),
        DetailsPanel(controller: c, report: report),
      ],
    );
  }
}

/// Pannello dei dettagli (quello che prima stava sempre in alto): solo in Test, a richiesta.
class DetailsPanel extends StatelessWidget {
  final DetectionController controller;
  final FrameReport? report;

  const DetailsPanel({super.key, required this.controller, required this.report});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final report = this.report;
    const text = TextStyle(color: Colors.white, fontSize: 13);
    return Container(
      constraints: const BoxConstraints(maxWidth: 460),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('${c.perfText} | analisi reali ${c.measuredHz.toStringAsFixed(1)}/s', style: text),
          if (c.thermalText.isNotEmpty) Text(c.thermalText, style: text),
          if (report != null) ...[
            Text(
              report.carrier == null
                  ? 'portatore: nessuno'
                  : 'portatore: ${report.carrier!.className} ${report.carrier!.confidence.toStringAsFixed(2)}',
              style: text,
            ),
            Text(
              'piedi nella zona: ${report.feetInZone}/${report.feetCells} celle (${report.feetPercent}%)',
              style: text,
            ),
            Text(report.zoneText, style: text),
            Text(
              'punteggio: ${report.score}   (allarme a $kScoreThreshold)',
              style: text.copyWith(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ],
          const Text(
            'zona: gialla = calibrazione/proposta, arancio = attiva · bianco = portatore · '
            'piedi: rosso = nella zona, azzurro = fuori',
            style: TextStyle(color: Colors.white70, fontSize: 11),
          ),
        ],
      ),
    );
  }
}
