// Overlay della logica (disegnato da Flutter sopra la camera).

import 'package:material_ui/material_ui.dart';

import 'package:landing_detector/logic/frame_report.dart';
import 'package:landing_detector/logic/landing_logic.dart';
import 'package:landing_detector/logic/zone_state.dart';
import 'package:landing_detector/ui/detection/grid_mapping.dart';

/// Disegna la griglia delle maschere sopra l'anteprima.
///
/// Un CustomPainter è come un onDraw/paintEvent in Qt: Flutter ci dà un Canvas e la
/// dimensione, noi disegniamo. Va rifatto a ogni frame (shouldRepaint → true).
///
/// Mappatura griglia → schermo: la camera è mostrata "a riempimento" (FILL_CENTER: l'immagine
/// è scalata finché copre tutto lo schermo e i bordi in eccesso sono tagliati). Usiamo la
/// stessa formula del plugin: scala = max(W/w, H/h), immagine centrata. Solo camera posteriore
/// (con quella frontale l'immagine sarebbe specchiata).
class LogicOverlayPainter extends CustomPainter {
  final LandingLogic logic;
  final FrameReport? report;
  final List<Offset> stroke; // bordo che si sta tracciando col dito (coordinate di griglia)
  final Offset? brushAt; // punto del pennello sotto il dito (coordinate di griglia), se si dipinge
  final double brushRadiusPx; // raggio del pennello sullo schermo

  LogicOverlayPainter(this.logic, this.report, {this.stroke = const [], this.brushAt, this.brushRadiusPx = 0});

  static final Paint _zoneActivePaint = Paint()..color = Colors.orange.withValues(alpha: 0.35);
  static final Paint _zoneCalibPaint = Paint()..color = Colors.yellow.withValues(alpha: 0.25);
  static final Paint _zoneProposalPaint = Paint()..color = Colors.yellow.withValues(alpha: 0.50);
  static final Paint _zoneEditPaint = Paint()..color = Colors.lightGreenAccent.withValues(alpha: 0.45);
  static final Paint _strokePaint = Paint()
    ..color = Colors.white
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3;
  static final Paint _bodyPaint = Paint()..color = Colors.white.withValues(alpha: 0.30);
  static final Paint _feetOutPaint = Paint()..color = Colors.cyanAccent.withValues(alpha: 0.75);
  static final Paint _feetInPaint = Paint()..color = Colors.red.withValues(alpha: 0.90);

  @override
  void paint(Canvas canvas, Size size) {
    final editing = logic.zoneState == ZoneState.editing;
    final mask = editing ? null : report?.carrier?.mask; // durante il disegno niente portatore
    final hasMask = mask != null && mask.isNotEmpty && mask[0].isNotEmpty;

    // Dimensioni della griglia: dalla maschera del portatore o, se manca, da quella della zona.
    final gw = hasMask ? mask[0].length : logic.gridW;
    final gh = hasMask ? mask.length : logic.gridH;
    if (gw == 0 || gh == 0) return;

    final map = GridMapping.fit(size, gw, gh);
    final scale = map.scale;
    final dx = map.dx; // negativo = bordo tagliato
    final dy = map.dy;

    // Disegna, riga per riga, i tratti orizzontali consecutivi di celle "dentro": un
    // rettangolo per tratto invece che uno per cella (migliaia di celle → poche decine di tratti).
    void drawRuns(int y, bool Function(int x) inside, Paint paint) {
      var x = 0;
      while (x < gw) {
        if (!inside(x)) {
          x++;
          continue;
        }
        final start = x;
        while (x < gw && inside(x)) {
          x++;
        }
        canvas.drawRect(Rect.fromLTWH(dx + start * scale, dy + y * scale, (x - start) * scale, scale), paint);
      }
    }

    // 1. Zona: arancio se attiva (quella che la logica usa davvero), gialla in calibrazione
    //    (maggioranza dei voti finora) e più intensa quando è proposta.
    final zonePaint = switch (logic.zoneState) {
      ZoneState.active => _zoneActivePaint,
      ZoneState.proposal => _zoneProposalPaint,
      ZoneState.editing => _zoneEditPaint,
      _ => _zoneCalibPaint, // "_" = tutti gli altri casi, come default: in uno switch C++
    };
    for (var y = 0; y < gh; y++) {
      drawRuns(y, (x) => logic.isDisplayZoneCell(x, y), zonePaint);
    }

    // Bordo in corso di tracciamento: una linea bianca che segue il dito.
    if (stroke.length > 1) {
      final path = Path()..moveTo(map.toScreen(stroke.first).dx, map.toScreen(stroke.first).dy);
      for (final p in stroke.skip(1)) {
        final s = map.toScreen(p);
        path.lineTo(s.dx, s.dy);
      }
      canvas.drawPath(path, _strokePaint);
    }

    // Pennello: cerchio sotto il dito, per vedere quanto prende.
    if (brushAt case final b?) {
      canvas.drawCircle(map.toScreen(b), brushRadiusPx, _strokePaint);
    }

    // 2. Portatore: corpo bianco; se è a terra, fascia dei piedi rossa (nella zona) o azzurra.
    if (!hasMask) return;
    final feetTop = report!.feetTop;
    for (var y = 0; y < gh; y++) {
      final row = mask[y];
      if (feetTop < 0 || y < feetTop) {
        drawRuns(y, (x) => row[x] > 0, _bodyPaint);
      } else {
        drawRuns(y, (x) => row[x] > 0 && logic.isZoneCell(x, y), _feetInPaint);
        drawRuns(y, (x) => row[x] > 0 && !logic.isZoneCell(x, y), _feetOutPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant LogicOverlayPainter oldDelegate) => true;
}
