// Tema grafico dell'app.

import 'package:material_ui/material_ui.dart';

/// Tema scuro: si legge meglio sopra la camera e in palestra.
ThemeData buildAppTheme() => ThemeData(
  colorScheme: .fromSeed(seedColor: Colors.orange, brightness: Brightness.dark),
);
