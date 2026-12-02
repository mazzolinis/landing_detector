// Comandi della schermata dal vivo: colonna a destra (orizzontale) o riga in basso (verticale).

import 'package:material_ui/material_ui.dart';

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/logic/zone_state.dart';
import 'package:landing_detector/ui/common/round_button.dart';
import 'package:landing_detector/ui/detection/detection_controller.dart';

/// I comandi, in colonna o in riga ("Flex" = Row o Column a seconda di [axis]).
/// Cambiano con lo stato della zona: proposta → Conferma/Correggi/Ricalibra; analisi ferma →
/// Riprova/Disegna a mano; disegno → strumenti del pennello; altrimenti i comandi abituali
/// (più occhio e ⚑ in Test).
///
/// Le azioni che non hanno bisogno della schermata vanno diritte al controller; le altre
/// (aprire un pannello, mostrare un messaggio) arrivano come callback dalla schermata.
class CommandBar extends StatelessWidget {
  final DetectionController controller;
  final Axis axis;
  final bool isTest;
  final VoidCallback onStartDrawing;
  final VoidCallback onConfirmDrawing;
  final VoidCallback onOpenSettings;

  const CommandBar({
    super.key,
    required this.controller,
    required this.axis,
    required this.isTest,
    required this.onStartDrawing,
    required this.onConfirmDrawing,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final children = switch (c.logic.zoneState) {
      // Solo icone (le scritte non entravano in verticale); il significato è nel messaggio al
      // centro e nei tooltip (tenendo premuto il pulsante).
      ZoneState.proposal => [
        RoundButton(Icons.check, 'Conferma zona', c.confirmZone, color: Colors.green, big: true),
        RoundButton(Icons.close, 'Ricalibra', c.recalibrate, color: Colors.red.withValues(alpha: 0.8), big: true),
        RoundButton(Icons.brush, 'Correggi', onStartDrawing, big: true),
        RoundButton(Icons.settings, 'Impostazioni', onOpenSettings),
      ],
      ZoneState.editing => [
        _ToolButton(c, Icons.gesture, 'Traccia bordo', BrushTool.trace),
        _ToolButton(c, Icons.brush, 'Aggiungi', BrushTool.add),
        _ToolButton(c, Icons.auto_fix_normal, 'Cancella', BrushTool.erase),
        _BrushSizeButton(c),
        RoundButton(Icons.check, 'Conferma disegno', onConfirmDrawing, color: Colors.green, big: true),
        RoundButton(
          Icons.close,
          'Annulla disegno',
          c.cancelDrawing,
          color: Colors.red.withValues(alpha: 0.8),
          big: true,
        ),
      ],
      ZoneState.gaveUp => [
        RoundButton(Icons.play_arrow, 'Riprova', c.resumeAnalysis, color: Colors.green, big: true),
        RoundButton(Icons.brush, 'Disegna a mano', onStartDrawing, big: true),
        RoundButton(Icons.settings, 'Impostazioni', onOpenSettings),
      ],
      _ => [
        RoundButton(Icons.settings, 'Impostazioni', onOpenSettings),
        if (isTest)
          RoundButton(
            c.showRaw ? Icons.visibility : Icons.visibility_off,
            c.showRaw ? 'Nascondi rilevamenti grezzi' : 'Mostra rilevamenti grezzi',
            c.toggleRaw,
          ),
        RoundButton(Icons.brush, 'Disegna zona', onStartDrawing),
        RoundButton(Icons.refresh, 'Ricalibra zona', c.recalibrate),
        if (isTest) RoundButton(Icons.flag, 'Segna landing', c.markLanding, color: Colors.red.withValues(alpha: 0.7)),
      ],
    };
    return Flex(direction: axis, mainAxisSize: MainAxisSize.min, children: children);
  }
}

/// Strumento del disegno: arancio se è quello scelto.
class _ToolButton extends StatelessWidget {
  final DetectionController controller;
  final IconData icon;
  final String tooltip;
  final BrushTool tool;

  const _ToolButton(this.controller, this.icon, this.tooltip, this.tool);

  @override
  Widget build(BuildContext context) => RoundButton(
    icon,
    tooltip,
    () => controller.selectTool(tool),
    color: controller.tool == tool ? Colors.orange : null,
  );
}

/// Dimensione del pennello: a ogni tocco piccolo → medio → grande → piccolo. Il pallino
/// nell'icona è grande quanto il pennello scelto.
class _BrushSizeButton extends StatelessWidget {
  final DetectionController controller;

  const _BrushSizeButton(this.controller);

  @override
  Widget build(BuildContext context) {
    final size = controller.brushSize;
    return Padding(
      padding: const EdgeInsets.all(6),
      child: IconButton.filled(
        tooltip: 'Pennello ${kBrushSizeNames[size]}',
        onPressed: controller.nextBrushSize,
        icon: SizedBox(
          width: 28,
          height: 28,
          child: Center(child: Icon(Icons.circle, size: 8.0 + 9 * size)),
        ),
        style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
      ),
    );
  }
}
