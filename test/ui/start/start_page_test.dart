// Test della schermata iniziale (senza telefono: niente camera, sensori e audio nativi).

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:landing_detector/main.dart';
import 'package:landing_detector/settings/app_settings.dart';

import '../../helpers/widget_helpers.dart';

void main() {
  for (final landscape in [false, true]) {
    for (final mode in ['test', 'match']) {
      testWidgets('Schermata iniziale ${landscape ? 'orizzontale' : 'verticale'}, modalità $mode', (tester) async {
        phoneScreen(tester, landscape: landscape);
        SharedPreferences.setMockInitialValues({'mode': mode});
        await tester.pumpWidget(const LandingApp(useSensors: false));
        await tester.pumpAndSettle();
        // Se qualcosa non ci stesse, Flutter segnalerebbe un "overflow" e il test fallirebbe.
        expect(find.text('AVVIA'), findsOneWidget);
        expect(find.text('Orientamento'), findsOneWidget);
        expect(find.text('Log'), mode == 'test' ? findsOneWidget : findsNothing); // log solo in Test
      });
    }
  }

  testWidgets('Le scelte vengono salvate e ritrovate al prossimo avvio', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const LandingApp(useSensors: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Partita'));
    await tester.tap(find.text('Verticale'));
    await tester.pump();
    await tester.tap(find.text('AVVIA'));
    await settle(tester);
    final saved = await AppSettings.load();
    expect(saved.mode, AppMode.match);
    expect(saved.orientation, OrientationChoice.portrait);
  });

  testWidgets('Impostazioni rovinate: si parte da quelle predefinite', (tester) async {
    SharedPreferences.setMockInitialValues({'fullLog': 'non un bool'}); // tipo sbagliato
    await tester.pumpWidget(const LandingApp(useSensors: false));
    await tester.pumpAndSettle();
    expect(find.text('AVVIA'), findsOneWidget);
  });
}
