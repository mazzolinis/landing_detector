// Schermata dal vivo: camera a tutto schermo + rete neurale + logica del fallo.
//
// Qui c'è solo la grafica (cosa si vede e dove). Lo stato e il comportamento (sensori, timer,
// calibrazione, log, allarme, disegno) stanno in DetectionController; i pezzi grafici in
// status_pill.dart, command_bar.dart, settings_sheet.dart e overlay_painter.dart.

import 'dart:async'; // unawaited

import 'package:flutter/services.dart'; // SystemChrome: barre di Android
import 'package:material_ui/material_ui.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/config/streaming_config.dart';
import 'package:landing_detector/logic/landing_logic.dart';
import 'package:landing_detector/logic/zone_state.dart';
import 'package:landing_detector/settings/app_settings.dart';
import 'package:landing_detector/ui/common/round_button.dart';
import 'package:landing_detector/ui/detection/command_bar.dart';
import 'package:landing_detector/ui/detection/detection_controller.dart';
import 'package:landing_detector/ui/detection/grid_mapping.dart';
import 'package:landing_detector/ui/detection/overlay_painter.dart';
import 'package:landing_detector/ui/detection/settings_sheet.dart';
import 'package:landing_detector/ui/detection/status_pill.dart';

/// Schermata principale: camera + rete neurale + logica del fallo.
class DetectionPage extends StatefulWidget {
  final AppSettings settings;
  final bool useSensors;

  /// Solo per i test: una logica già preparata (es. con la zona proposta), per controllare la
  /// schermata in ogni stato senza camera.
  final LandingLogic? logic;

  const DetectionPage({super.key, this.settings = const AppSettings(), this.useSensors = true, this.logic});

  @override
  State<DetectionPage> createState() => _DetectionPageState();
}

class _DetectionPageState extends State<DetectionPage> {
  // "late": inizializzato al primo uso, quando "widget" è già disponibile.
  late final DetectionController _c = DetectionController(
    settings: widget.settings,
    useSensors: widget.useSensors,
    logic: widget.logic,
  );

  @override
  void initState() {
    super.initState();
    _c.addListener(_onControllerChanged); // il controller è cambiato → si ridisegna
    // Tutto schermo, come l'app fotocamera: le barre di Android si riaprono scorrendo dal bordo
    // e si richiudono da sole ("immersiveSticky").
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)); // barre di nuovo visibili
    _c.removeListener(_onControllerChanged);
    _c.dispose();
    super.dispose();
  }

  /// Messaggio breve in basso (SnackBar), che sparisce da solo.
  void _showMessage(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _onStartDrawing() => _c.startDrawing(portrait: MediaQuery.of(context).orientation == Orientation.portrait);

  void _onConfirmDrawing() {
    if (!_c.confirmDrawing()) _showMessage('La zona è vuota: traccia il bordo o usa Aggiungi');
  }

  void _onDrawEnd() {
    if (!_c.drawEnd()) _showMessage('Bordo troppo piccolo: disegna tutto il contorno della zona');
  }

  /// Messaggio al centro, se serve (null = nessun messaggio). "switch" con condizioni ("when").
  String? _centerMessage() {
    if (_c.modelError != null) return _c.modelError;
    final waiting = _c.logic.zoneText.contains('attesa');
    return switch (_c.logic.zoneState) {
      ZoneState.calibrating when waiting => 'Calibrazione: tieni fermo il telefono',
      ZoneState.calibrating => 'Calibrazione della zona…',
      ZoneState.gaveUp => 'Zona non trovata: ▶ riprova · ✏ disegna a mano',
      ZoneState.proposal => 'Zona proposta: ✓ conferma · ✕ ricalibra · ✏ correggi',
      _ => null,
    };
  }

  // ------------------------------------------------------------------------------------------
  // Schermata dal vivo: camera a tutto schermo, pillola di stato, comandi su un bordo.
  // Stessi pezzi in verticale e in orizzontale: cambia solo dove vengono messi.
  // ------------------------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final logic = c.logic;
    final report = c.report;
    final isTest = widget.settings.isTest;
    final editing = logic.zoneState == ZoneState.editing;
    final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    final commands = CommandBar(
      controller: c,
      axis: landscape ? Axis.vertical : Axis.horizontal,
      isTest: isTest,
      onStartDrawing: _onStartDrawing,
      onConfirmDrawing: _onConfirmDrawing,
      onOpenSettings: () => showSettingsSheet(context, c),
    );

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // Livello 1: camera + rete (se showRaw, il plugin disegna anche box e maschere grezzi).
          YOLOView(
            modelPath: 'assets/models/${modelNameFor(widget.settings.orientation)}.tflite',
            task: YOLOTask.segment,
            controller: c.yolo,
            confidenceThreshold: 0.25,
            streamingConfig: streamingConfigFor(
              active: false,
              calibrating: true,
              pcAddress: widget.settings.usePc ? widget.settings.pcAddress : null,
            ),
            onResult: c.onResult,
            onPerformanceMetrics: c.onPerformance,
            onModelError: c.onModelError,
          ),

          // Livello 2: il nostro overlay, grande quanto la camera (Positioned.fill).
          // Normalmente IgnorePointer: i tocchi passano alla camera (tap per mettere a fuoco).
          // Durante il disegno un GestureDetector riceve il dito; LayoutBuilder dà la dimensione
          // del riquadro, che serve a convertire i punti dello schermo in celle della griglia.
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final paint = CustomPaint(
                  size: constraints.biggest,
                  painter: LogicOverlayPainter(
                    logic,
                    report,
                    stroke: c.stroke,
                    brushAt: c.tool == BrushTool.trace ? null : c.lastBrush,
                    brushRadiusPx: kBrushSizesPx[c.brushSize],
                  ),
                );
                if (!editing) return IgnorePointer(child: paint);
                final map = GridMapping.fit(constraints.biggest, logic.gridW, logic.gridH);
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (d) => c.drawStart(d.localPosition, map),
                  onPanUpdate: (d) => c.drawUpdate(d.localPosition, map),
                  onPanEnd: (_) => _onDrawEnd(),
                  onTapDown: (d) => c.drawStart(d.localPosition, map), // un tocco = una pennellata
                  onTapUp: (_) => _onDrawEnd(),
                  child: paint,
                );
              },
            ),
          ),

          // Livello 3: bordo rosso lampeggiante dopo un allarme.
          if (c.alarmFlash)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(border: Border.all(color: Colors.red, width: 14)),
                ),
              ),
            ),

          // Livello 3b: bordo arancione fisso mentre non arrivano risultati (PC che non risponde);
          // il suono parte solo se il collegamento è perso davvero (vedi kPcFailedAttemptsForSound).
          if (c.noResults)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(border: Border.all(color: Colors.orange, width: 14)),
                ),
              ),
            ),

          // Livello 4: tutto ciò che sta sopra l'immagine, dentro l'area sicura (SafeArea: lontano
          // da notch e angoli arrotondati).
          SafeArea(
            child: Stack(
              children: [
                // Pillola di stato (e pannello dettagli) in alto a sinistra.
                Positioned(
                  left: 12,
                  top: 12,
                  right: landscape ? 120 : 12,
                  child: StatusArea(controller: c, isTest: isTest),
                ),

                // Messaggio breve al centro (calibrazione, analisi ferma, errore del modello).
                // L'avviso "nessun risultato" ha la precedenza (tranne l'errore del modello).
                if (c.noResults && c.modelError == null)
                  Align(
                    alignment: const Alignment(0, -0.35),
                    child: MessageBox(
                      '⚠ ${c.noResultsReason.toUpperCase()}\nnessun rilevamento, nessun allarme'
                      '${c.pcFailedAttempts > 0 ? '\nriconnessione: ${c.pcFailedAttempts} tentativi falliti' : ''}',
                      color: Colors.deepOrange.shade900.withValues(alpha: 0.85),
                    ),
                  )
                else if (_centerMessage() case final message?)
                  Align(alignment: const Alignment(0, -0.35), child: MessageBox(message)),

                // Comandi: colonna a destra (orizzontale) o riga in basso (verticale). Durante il
                // disegno diventano gli strumenti del pennello.
                landscape
                    ? Positioned(right: 12, top: 0, bottom: 0, child: Center(child: commands))
                    : Positioned(left: 0, right: 0, bottom: 16, child: Center(child: commands)),

                // Contatori in basso a sinistra (solo Test).
                if (isTest && !editing)
                  Positioned(
                    left: 12,
                    bottom: landscape ? 12 : 96,
                    child: MessageBox('allarmi ${c.autoAlarms} · segnati ${c.manualAlarms}', small: true),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
