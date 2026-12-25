// Test delle impostazioni della schermata iniziale.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:landing_detector/settings/app_settings.dart';

void main() {
  test('impostazioni: orientamenti permessi e descrizione', () {
    expect(const AppSettings().deviceOrientations, hasLength(2)); // orizzontale: due versi
    expect(const AppSettings(orientation: OrientationChoice.portrait).deviceOrientations, hasLength(1));
    expect(const AppSettings(orientation: OrientationChoice.auto).deviceOrientations, isEmpty); // = tutti
    expect(const AppSettings(mode: AppMode.match, fullLog: true).describe(), contains('log nessuno'));
    expect(const AppSettings(fullLog: true).describe(), contains('log completo'));
  });

  test('rete: PC solo con un indirizzo; scelta e ultimo PC salvati', () async {
    expect(const AppSettings().usePc, isFalse);
    expect(const AppSettings(network: NetworkChoice.pc).usePc, isFalse); // PC non ancora scelto
    const pc = AppSettings(network: NetworkChoice.pc, pcAddress: '10.0.0.2:5005');
    expect(pc.usePc, isTrue);
    expect(pc.describe(), contains('rete PC 10.0.0.2:5005'));
    expect(const AppSettings(pcAddress: '10.0.0.2:5005').describe(), contains('rete telefono'));

    SharedPreferences.setMockInitialValues({});
    await pc.save();
    final back = await AppSettings.load();
    expect(back.network, NetworkChoice.pc);
    expect(back.pcAddress, '10.0.0.2:5005');
  });
}
