// Test della conversione griglia ↔ schermo.

import 'dart:ui' show Offset, Size;

import 'package:flutter_test/flutter_test.dart';

import 'package:landing_detector/ui/detection/grid_mapping.dart';

void main() {
  test('GridMapping: schermo ↔ griglia, con i bordi tagliati come la camera', () {
    // Griglia 120x160 (verticale) su schermo 400x800: scala = max(400/120, 800/160) = 5,
    // larghezza 600 px > 400 → 100 px tagliati per lato (dx = -100).
    final map = GridMapping.fit(const Size(400, 800), 120, 160);
    expect(map.scale, 5);
    expect(map.dx, -100);
    expect(map.dy, 0);
    expect(map.toGrid(const Offset(200, 400)), const Offset(60, 80)); // centro → centro
    expect(map.toScreen(map.toGrid(const Offset(37, 512))), const Offset(37, 512));
  });
}
