import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import 'package:landing_detector/logic/mask_grid.dart';

void main() {
  // Come arriva dal plugin: una mappa per rilevamento, maschera 4x3 come byte (Uint8List).
  Map<String, Object> detection({Uint8List? bytes, int w = 4, int h = 3}) => {
    'classIndex': 0,
    'className': 'carrier_ground',
    'confidence': 0.8,
    'boundingBox': {'left': 0.0, 'top': 0.0, 'right': 1.0, 'bottom': 1.0},
    'normalizedBox': {'left': 0.0, 'top': 0.0, 'right': 1.0, 'bottom': 1.0},
    'maskBytes': ?bytes, // "?": la chiave c'è solo se bytes non è null
    if (bytes != null) 'maskWidth': w,
    if (bytes != null) 'maskHeight': h,
  };

  // Riga 0: niente; riga 1: celle 1 e 2; riga 2: cella 3.
  final bytes = Uint8List.fromList([0, 0, 0, 0, 0, 1, 1, 0, 0, 0, 0, 1]);

  test('il plugin legge i byte della maschera e MaskGrid li indicizza come y * w + x', () {
    final m = MaskGrid.of(YOLOResult.fromMap(detection(bytes: bytes)))!;
    expect((m.w, m.h), (4, 3));
    expect(m.at(1, 1) && m.at(2, 1) && m.at(3, 2), isTrue);
    expect(m.at(0, 0) || m.at(3, 1) || m.at(0, 2), isFalse);
    expect([for (var y = 0; y < 3; y++) m.rowHasAny(y)], [false, true, true]);
    expect(m.count, 3);
  });

  test('senza maschera o con dimensioni sbagliate → null', () {
    expect(MaskGrid.of(YOLOResult.fromMap(detection())), isNull);
    expect(MaskGrid.of(YOLOResult.fromMap(detection(bytes: bytes, w: 5))), isNull);
  });
}
