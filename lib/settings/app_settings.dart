// Le scelte della schermata iniziale e il loro salvataggio sul telefono.

import 'package:flutter/services.dart'; // DeviceOrientation: orientamento dello schermo
import 'package:shared_preferences/shared_preferences.dart'; // impostazioni salvate sul telefono

enum AppMode { match, test } // Partita / Test

enum ClipQuality { low, high } // qualità delle micro-clip (le clip arriveranno con un passo futuro)

enum OrientationChoice { landscape, portrait, auto }

/// Le scelte della schermata iniziale, salvate sul telefono (SharedPreferences = un piccolo
/// archivio chiave → valore dell'app, che resta anche chiudendo l'app).
class AppSettings {
  final AppMode mode;
  final ClipQuality clipQuality;
  final bool fullLog; // solo in Test
  final OrientationChoice orientation;

  const AppSettings({
    this.mode = AppMode.test,
    this.clipQuality = ClipQuality.low,
    this.fullLog = false,
    this.orientation = OrientationChoice.landscape,
  });

  bool get isTest => mode == AppMode.test;

  /// Copia con alcuni campi cambiati (l'oggetto è immutabile, come una struct const).
  AppSettings copyWith({AppMode? mode, ClipQuality? clipQuality, bool? fullLog, OrientationChoice? orientation}) =>
      AppSettings(
        mode: mode ?? this.mode,
        clipQuality: clipQuality ?? this.clipQuality,
        fullLog: fullLog ?? this.fullLog,
        orientation: orientation ?? this.orientation,
      );

  /// Orientamenti permessi durante la sessione (vuoto = tutti, cioè "automatico").
  List<DeviceOrientation> get deviceOrientations => switch (orientation) {
    OrientationChoice.landscape => [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
    OrientationChoice.portrait => [DeviceOrientation.portraitUp],
    OrientationChoice.auto => [],
  };

  String describe() =>
      'modalità ${isTest ? 'Test' : 'Partita'} | orientamento ${orientation.name} | '
      'clip ${clipQuality.name} | log ${!isTest
          ? 'nessuno'
          : fullLog
          ? 'completo'
          : 'ridotto'}';

  /// Gli enum si salvano con il loro nome ("test", "landscape"…); un valore sconosciuto o mancante
  /// (primo avvio) torna al predefinito.
  static Future<AppSettings> load() async {
    final p = await SharedPreferences.getInstance();
    T pick<T extends Enum>(List<T> values, String key, T fallback) => values.asNameMap()[p.getString(key)] ?? fallback;
    const d = AppSettings();
    return AppSettings(
      mode: pick(AppMode.values, 'mode', d.mode),
      clipQuality: pick(ClipQuality.values, 'clipQuality', d.clipQuality),
      fullLog: p.getBool('fullLog') ?? d.fullLog,
      orientation: pick(OrientationChoice.values, 'orientation', d.orientation),
    );
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('mode', mode.name);
    await p.setString('clipQuality', clipQuality.name);
    await p.setBool('fullLog', fullLog);
    await p.setString('orientation', orientation.name);
  }
}
