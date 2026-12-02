// Test del disegno sulla griglia: riempimento del poligono e pennello.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:landing_detector/logic/zone_grid.dart';

import '../helpers/fake_detections.dart';

void main() {
  test('fillPolygon: un quadrato riempie le celle col centro dentro', () {
    final cells = fillPolygon(const [Offset(2, 2), Offset(6, 2), Offset(6, 5), Offset(2, 5)], w, h);
    expect(cells.where((c) => c == 1).length, 4 * 3); // colonne 2..5, righe 2..4
    expect(cells[3 * w + 4], 1);
    expect(cells[3 * w + 6], 0);
    expect(fillPolygon(const [Offset(1, 1), Offset(3, 3)], w, h).contains(1), isFalse); // < 3 punti
  });

  test('pennello: aggiunge e cancella un tratto continuo', () {
    final cells = Uint8List(w * h);
    paintStroke(cells, w, h, const Offset(2.5, 10.5), const Offset(17.5, 10.5), 1.0, 1);
    for (var x = 2; x <= 17; x++) {
      expect(cells[10 * w + x], 1, reason: 'colonna $x'); // nessun buco lungo il tratto
    }
    paintDisc(cells, w, h, const Offset(10.5, 10.5), 1.0, 0);
    expect(cells[10 * w + 10], 0);
    expect(cells[10 * w + 2], 1);
  });
}
