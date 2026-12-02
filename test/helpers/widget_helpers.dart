// Strumenti comuni ai test dell'interfaccia (senza telefono: niente camera, sensori e audio nativi).

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import 'package:landing_detector/logic/landing_logic.dart';
import 'package:landing_detector/logic/zone_state.dart';
import 'package:landing_detector/main.dart';
import 'package:landing_detector/ui/start/start_page.dart';

/// Schermo da telefono: 2400x1080 pixel fisici, in verticale o in orizzontale.
void phoneScreen(WidgetTester tester, {required bool landscape}) {
  tester.view.physicalSize = landscape ? const Size(2400, 1080) : const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.6;
  addTearDown(tester.view.reset);
}

/// Avvia l'app e preme "AVVIA" (con le impostazioni salvate in [prefs]).
Future<void> openLive(WidgetTester tester, {Map<String, Object> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues(prefs); // archivio delle impostazioni finto e vuoto
  await tester.pumpWidget(const LandingApp(useSensors: false));
  await tester.pumpAndSettle(); // aspetta la lettura delle impostazioni
  await tester.tap(find.byKey(kStartButtonKey));
  await settle(tester);
}

/// Fa avanzare il tempo di 1 s (animazioni di pagine e pannelli). Nella schermata della camera
/// non si può usare pumpAndSettle: il riepilogo ogni 10 s aggiorna sempre lo schermo, quindi
/// "aspettare che tutto si fermi" non finirebbe mai.
Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// Logica portata nello stato voluto senza camera: zona proposta (3 s di frame con la zona)
/// oppure analisi ferma (nessuna zona per molto tempo). Griglia 120x160 (verticale).
LandingLogic logicIn(ZoneState target) {
  final logic = LandingLogic();
  final zone = YOLOResult(
    classIndex: 0,
    className: 'forbidden_area',
    confidence: 0.9,
    boundingBox: Rect.zero,
    normalizedBox: Rect.zero,
    mask: [for (var y = 0; y < 160; y++) List<double>.filled(120, y > 100 ? 1 : 0)],
  );
  final t0 = DateTime(2026, 1, 1, 12);
  for (var i = 0; logic.zoneState != target && i < 1000; i++) {
    logic.process(target == ZoneState.proposal ? [zone] : [], now: t0.add(Duration(milliseconds: 125 * i)));
  }
  expect(logic.zoneState, target);
  return logic;
}
