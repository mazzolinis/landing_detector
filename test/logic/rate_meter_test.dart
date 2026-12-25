// Test del ritmo reale di analisi.

import 'package:flutter_test/flutter_test.dart';

import 'package:landing_detector/logic/rate_meter.dart';

void main() {
  final t0 = DateTime(2026, 12, 24, 21, 0);
  DateTime at(int ms) => t0.add(Duration(milliseconds: ms));

  test('Parte dal primo intervallo e segue la media', () {
    final m = RateMeter();
    m.tick(at(0));
    expect(m.hz, 0); // un solo risultato: nessun intervallo ancora
    m.tick(at(40));
    expect(m.hz, closeTo(25, 0.01)); // primo campione preso così com'è
    m.tick(at(60)); // 50/s
    expect(m.hz, closeTo(0.8 * 25 + 0.2 * 50, 0.01));
  });

  test("Dopo reset il ritmo è 0 e il buco non entra nella media", () {
    final m = RateMeter();
    for (var i = 0; i <= 20; i++) {
      m.tick(at(i * 33));
    }
    expect(m.hz, closeTo(30.3, 0.1));
    m.reset(); // il PC non risponde più
    expect(m.hz, 0);
    m.tick(at(20000)); // primo risultato dopo 19 s: non diventa un campione da 0.05/s
    expect(m.hz, 0);
    m.tick(at(20033));
    expect(m.hz, closeTo(30.3, 0.1));
  });
}
