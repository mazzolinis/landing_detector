// Test delle impostazioni della schermata iniziale.

import 'package:flutter_test/flutter_test.dart';

import 'package:landing_detector/settings/app_settings.dart';

void main() {
  test('impostazioni: orientamenti permessi e descrizione', () {
    expect(const AppSettings().deviceOrientations, hasLength(2)); // orizzontale: due versi
    expect(const AppSettings(orientation: OrientationChoice.portrait).deviceOrientations, hasLength(1));
    expect(const AppSettings(orientation: OrientationChoice.auto).deviceOrientations, isEmpty); // = tutti
    expect(const AppSettings(mode: AppMode.match, fullLog: true).describe(), contains('log nessuno'));
    expect(const AppSettings(fullLog: true).describe(), contains('log completo'));
  });
}
