// Foto della schermata iniziale senza telefono (test "golden": Flutter disegna la schermata in un
// PNG, con i caratteri veri invece dei quadratini dei test normali).
//
//   flutter test tool/screenshot_test.dart --update-goldens
//
// Le immagini finiscono in tool/screenshots/ (ignorata da git). Sta in tool/ e non in test/ perché
// non è un controllo: il disegno dei caratteri cambia un po' tra PC e versioni di Flutter.
// setMockInitialValues è pensata per i test: qui siamo in un test, ma fuori da test/.
// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:landing_detector/main.dart';

import '../test/helpers/widget_helpers.dart';

Future<void> _loadFont(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
  }
  await loader.load();
}

void main() {
  setUpAll(() async {
    final sdk = Platform.environment['FLUTTER_ROOT']!;
    final dir = '$sdk/bin/cache/artifacts/material_fonts';
    await _loadFont('Roboto', [
      for (final w in ['Regular', 'Medium', 'Bold', 'Light']) '$dir/Roboto-$w.ttf',
    ]);
    await _loadFont('MaterialIcons', ['$dir/MaterialIcons-Regular.otf']);
  });

  for (final landscape in [false, true]) {
    for (final mode in ['test', 'match']) {
      testWidgets('foto ${landscape ? 'orizzontale' : 'verticale'} $mode', (tester) async {
        phoneScreen(tester, landscape: landscape);
        SharedPreferences.setMockInitialValues({'mode': mode});
        await tester.pumpWidget(const LandingApp(useSensors: false));
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('screenshots/start_${landscape ? 'land' : 'port'}_$mode.png'),
        );
      });
    }
  }
}
