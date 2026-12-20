// Test dell'overlay della logica: si disegna su una tela finta, senza schermo.

import 'dart:ui' show Canvas, Offset, PictureRecorder, Size;

import 'package:flutter_test/flutter_test.dart';

import 'package:landing_detector/logic/landing_logic.dart';
import 'package:landing_detector/ui/detection/overlay_painter.dart';

import '../../helpers/fake_detections.dart';

void main() {
  // ------------------------------------------------------------------------------------------
  // Overlay
  // ------------------------------------------------------------------------------------------

  test('overlay: si disegna senza errori in ogni stato della zona', () {
    final calibrating = LandingLogic();
    final calibReport = calibrating.process([zone, groundInZone]);
    final proposal = LandingLogic();
    final proposalReport = calibrate(proposal, (_) => [zone, groundInZone]).last;
    final active = activeLogic();
    final activeReport = active.process([groundInZone]);
    final rotated = det('carrier_ground', 0.5, rectMask(0, 0, 14, 29, gw: 15, gh: 30));

    final cases = [
      (calibrating, calibReport),
      (proposal, proposalReport),
      (active, activeReport),
      (active, active.process([rotated])), // griglia cambiata → ricalibrazione
      (LandingLogic(), null),
      (activeLogic()..startEditing(fallbackW: w, fallbackH: h), activeReport), // disegno
    ];
    for (final (logic, report) in cases) {
      LogicOverlayPainter(
        logic,
        report,
        stroke: const [Offset(1, 1), Offset(5, 3), Offset(2, 8)],
      ).paint(Canvas(PictureRecorder()), const Size(400, 800));
    }
  });
}
