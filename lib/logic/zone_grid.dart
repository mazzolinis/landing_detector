// Disegno della zona sulla griglia delle maschere (Dart puro, testabile): riempimento di un
// poligono e pennello. Le celle sono un array piatto: cella (x, y) → indice y * w + x.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

/// Riempie il poligono chiuso [pts] (coordinate di griglia): 1 = cella con il centro dentro.
/// Metodo a "scansione di righe": per ogni riga si cercano i punti in cui i lati del poligono
/// la attraversano e si riempie tra un attraversamento e il successivo (regola pari/dispari).
Uint8List fillPolygon(List<Offset> pts, int w, int h) {
  final out = Uint8List(w * h);
  if (pts.length < 3) return out;
  for (var y = 0; y < h; y++) {
    final cy = y + 0.5; // centro della riga
    final xs = <double>[];
    for (var i = 0; i < pts.length; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % pts.length]; // l'ultimo punto si collega al primo: bordo chiuso
      if ((a.dy <= cy && b.dy > cy) || (b.dy <= cy && a.dy > cy)) {
        xs.add(a.dx + (cy - a.dy) * (b.dx - a.dx) / (b.dy - a.dy));
      }
    }
    xs.sort();
    for (var k = 0; k + 1 < xs.length; k += 2) {
      final from = math.max(0, (xs[k] - 0.5).ceil());
      final to = math.min(w, (xs[k + 1] - 0.5).ceil());
      for (var x = from; x < to; x++) {
        out[y * w + x] = 1;
      }
    }
  }
  return out;
}

/// Pennello: mette a [value] (1 aggiungi, 0 cancella) le celle entro [radius] celle da [c].
void paintDisc(Uint8List cells, int w, int h, Offset c, double radius, int value) {
  final r = math.max(radius, 0.6); // almeno la cella sotto il dito
  final x0 = math.max(0, (c.dx - r).floor()), x1 = math.min(w - 1, (c.dx + r).ceil());
  final y0 = math.max(0, (c.dy - r).floor()), y1 = math.min(h - 1, (c.dy + r).ceil());
  for (var y = y0; y <= y1; y++) {
    for (var x = x0; x <= x1; x++) {
      final ddx = x + 0.5 - c.dx, ddy = y + 0.5 - c.dy;
      if (ddx * ddx + ddy * ddy <= r * r) cells[y * w + x] = value;
    }
  }
}

/// Pennello trascinato da [from] a [to]: dischi ravvicinati lungo il segmento, così anche un
/// movimento veloce del dito (punti lontani tra due eventi) lascia un tratto continuo.
void paintStroke(Uint8List cells, int w, int h, Offset from, Offset to, double radius, int value) {
  final steps = math.max(1, ((to - from).distance / math.max(radius * 0.5, 0.3)).ceil());
  for (var i = 0; i <= steps; i++) {
    paintDisc(cells, w, h, Offset.lerp(from, to, i / steps)!, radius, value);
  }
}
