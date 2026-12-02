// Tema grafico dell'app: colori e stili comuni.
//
// In Flutter il tema (ThemeData) è un "foglio di stile" globale: i widget che non hanno un colore
// scritto a mano lo prendono da qui (Theme.of(context)). Cambiarlo cambia tutta l'app.

import 'package:material_ui/material_ui.dart';

import 'package:landing_detector/settings/app_settings.dart';

/// Colore della modalità Partita: arancio, il colore "di marca" dell'app.
const Color kMatchColor = Color(0xFFFF9F1C);

/// Colore della modalità Test: azzurro, per distinguerla a colpo d'occhio dalla Partita.
const Color kTestColor = Color(0xFF3EC1D3);

/// Sfondo delle schermate fuori dalla camera: quasi nero neutro (il tema generato dal solo
/// arancio dava uno sfondo marroncino).
const Color _kBackground = Color(0xFF121416);

/// Colore che identifica una modalità (schede della schermata iniziale, pulsante Avvia).
Color modeColor(AppMode mode) => switch (mode) {
  AppMode.match => kMatchColor,
  AppMode.test => kTestColor,
};

/// Tema scuro: si legge meglio sopra la camera e in palestra.
/// `fromSeed` ricava tutta la tavolozza da un colore; poi si correggono a mano gli sfondi.
ThemeData buildAppTheme() {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: kMatchColor,
        brightness: Brightness.dark,
        dynamicSchemeVariant: DynamicSchemeVariant.fidelity, // arancio vero, non spento
      ).copyWith(
        surface: _kBackground,
        surfaceContainerLow: const Color(0xFF1A1D20),
        surfaceContainer: const Color(0xFF1F2327),
        surfaceContainerHigh: const Color(0xFF272C31),
        outlineVariant: const Color(0xFF3A4046),
      );
  return ThemeData(colorScheme: scheme, scaffoldBackgroundColor: _kBackground);
}
