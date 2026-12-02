// Conversione tra la griglia delle maschere e i pixel dello schermo.

import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

/// Conversione tra griglia delle maschere e schermo. È la stessa formula del plugin: la camera è
/// mostrata "a riempimento" (FILL_CENTER), scala = max(W/w, H/h), immagine centrata; i bordi che
/// escono dallo schermo sono tagliati (dx, dy negativi).
class GridMapping {
  final double scale; // pixel dello schermo per cella
  final double dx, dy; // posizione sullo schermo dell'angolo (0, 0) della griglia

  const GridMapping(this.scale, this.dx, this.dy);

  /// "factory": un costruttore che calcola i campi prima di creare l'oggetto.
  factory GridMapping.fit(Size screen, int gw, int gh) {
    final s = math.max(screen.width / gw, screen.height / gh);
    return GridMapping(s, (screen.width - gw * s) / 2, (screen.height - gh * s) / 2);
  }

  /// Punto della griglia (in celle, anche frazionarie) → punto dello schermo.
  Offset toScreen(Offset g) => Offset(dx + g.dx * scale, dy + g.dy * scale);

  /// Punto dello schermo (es. il dito) → punto della griglia.
  Offset toGrid(Offset p) => Offset((p.dx - dx) / scale, (p.dy - dy) / scale);
}
