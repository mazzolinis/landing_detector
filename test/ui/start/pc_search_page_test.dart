// Test della schermata di ricerca del PC (senza rete: gli annunci si passano a mano).

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:landing_detector/remote/pc_discovery.dart';
import 'package:landing_detector/ui/start/pc_search_page.dart';

import '../../helpers/widget_helpers.dart';

List<int> announcement(String name, {bool busy = false}) =>
    utf8.encode('LDA1${jsonEncode({'v': 1, 'name': name, 'port': 5005, 'model': 'm', 'prec': 'FP16', 'busy': busy})}');

/// Apre la ricerca dentro una schermata di partenza, per leggere cosa restituisce "Collega".
Future<(PcDiscovery, List<String?>)> openSearch(WidgetTester tester, {String last = ''}) async {
  final discovery = PcDiscovery(listen: false);
  final results = <String?>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => results.add(
            await Navigator.of(context).push<String>(
              MaterialPageRoute(
                builder: (_) => PcSearchPage(
                  lastAddress: last,
                  manualHint: '127.0.0.1:5005',
                  accent: Colors.orange,
                  createDiscovery: () => discovery,
                ),
              ),
            ),
          ),
          child: const Text('apri'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('apri'));
  await settle(tester); // non pumpAndSettle: la rotellina "cerco i PC" gira sempre
  return (discovery, results);
}

void main() {
  testWidgets('Il primo PC libero trovato viene scelto; Collega restituisce il suo indirizzo', (tester) async {
    final (d, results) = await openSearch(tester);
    expect(find.text('SCEGLI UN PC'), findsOneWidget); // niente ancora
    d.handleDatagram(announcement('occupato', busy: true), '10.0.0.9');
    d.handleDatagram(announcement('pc-casa'), '10.0.0.2');
    await tester.pump();
    expect(find.textContaining('occupato da un altro telefono'), findsOneWidget);
    await tester.tap(find.byKey(kConnectButtonKey));
    await settle(tester);
    expect(results, ['10.0.0.2:5005']);
  });

  testWidgets("Aiuto dopo 5 s senza PC; indietro non restituisce nulla", (tester) async {
    final (_, results) = await openSearch(tester);
    expect(find.textContaining('Nessun PC trovato'), findsNothing);
    await tester.pump(kSearchHintAfter);
    expect(find.textContaining('Nessun PC trovato'), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    expect(results, [null]);
  });

  testWidgets("L'ultimo PC usato: proposto a mano, poi scelto appena si annuncia", (tester) async {
    final (d, results) = await openSearch(tester, last: '10.0.0.3:5005');
    expect(find.byKey(kManualAddressKey), findsOneWidget); // campo già aperto con l'ultimo indirizzo
    d.handleDatagram(announcement('altro'), '10.0.0.2');
    d.handleDatagram(announcement('ultimo'), '10.0.0.3');
    await tester.pump();
    expect(find.byKey(kManualAddressKey), findsNothing); // scelto il PC annunciato
    await tester.tap(find.byKey(kConnectButtonKey));
    await settle(tester);
    expect(results, ['10.0.0.3:5005']);
  });

  testWidgets('Indirizzo a mano: pulsante spento se sbagliato, porta di default se manca', (tester) async {
    final (_, results) = await openSearch(tester);
    await tester.tap(find.text('Indirizzo a mano'));
    await tester.pump();
    await tester.enterText(find.byKey(kManualAddressKey), '192.168.1.5:abc');
    await tester.pump();
    expect(find.text('Indirizzo non valido'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(kConnectButtonKey)).onPressed, isNull);
    await tester.enterText(find.byKey(kManualAddressKey), '192.168.1.5');
    await tester.pump();
    await tester.tap(find.byKey(kConnectButtonKey));
    await settle(tester);
    expect(results, ['192.168.1.5:5005']);
  });

  testWidgets("A mano con l'ultimo PC annunciato: il campo propone l'indirizzo del cavo", (tester) async {
    final (d, results) = await openSearch(tester, last: '10.0.0.3:5005');
    d.handleDatagram(announcement('ultimo'), '10.0.0.3');
    await tester.pump();
    await tester.tap(find.text('Indirizzo a mano'));
    await tester.pump();
    expect(tester.widget<TextField>(find.byKey(kManualAddressKey)).controller!.text, '127.0.0.1:5005');
    await tester.tap(find.byKey(kConnectButtonKey));
    await settle(tester);
    expect(results, ['127.0.0.1:5005']);
  });

  testWidgets('Scrivendo nel campo a mano, un PC che si annuncia non cambia la scelta', (tester) async {
    final (d, results) = await openSearch(tester, last: '10.0.0.3:5005');
    await tester.enterText(find.byKey(kManualAddressKey), '127.0.0.1:5005'); // campo già aperto
    await tester.pump();
    d.handleDatagram(announcement('ultimo'), '10.0.0.3'); // arriva mentre si scrive
    await tester.pump();
    expect(find.byKey(kManualAddressKey), findsOneWidget);
    await tester.tap(find.byKey(kConnectButtonKey));
    await settle(tester);
    expect(results, ['127.0.0.1:5005']);
  });
}
