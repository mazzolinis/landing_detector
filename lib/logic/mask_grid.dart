// Maschera di un rilevamento sulla griglia delle maschere, come arriva dal plugin: un byte per
// cella (1 = dentro l'oggetto, 0 = fuori), riga dopo riga.
//
// Prima il plugin mandava ogni maschera come righe di double (8 byte per cella): 320x240 celle in
// modalità PC = ~600 KB a maschera. Come byte sono 8 volte meno, in un solo blocco (Uint8List,
// come un std::vector<uint8_t>), ed è lo stesso formato delle zone (zone_grid, ZoneCalibrator).

import 'dart:typed_data';

import 'package:ultralytics_yolo/ultralytics_yolo.dart';

class MaskGrid {
  final int w;
  final int h;

  /// Cella (x, y) → cells[y * w + x].
  final Uint8List cells;

  const MaskGrid(this.w, this.h, this.cells);

  /// La maschera di [r], oppure null se il rilevamento non ne ha (es. una classe di cui il plugin
  /// non manda la maschera) o se le dimensioni non tornano.
  static MaskGrid? of(YOLOResult r) {
    final bytes = r.maskBytes;
    if (bytes == null || r.maskWidth <= 0 || r.maskHeight <= 0) return null;
    if (bytes.length != r.maskWidth * r.maskHeight) return null;
    return MaskGrid(r.maskWidth, r.maskHeight, bytes);
  }

  /// La cella (x, y) è dentro l'oggetto.
  bool at(int x, int y) => cells[y * w + x] != 0;

  /// La riga y ha almeno una cella dentro.
  bool rowHasAny(int y) {
    for (var i = y * w; i < (y + 1) * w; i++) {
      if (cells[i] != 0) return true;
    }
    return false;
  }

  /// Quante celle sono dentro.
  int get count {
    var n = 0;
    for (final c in cells) {
      if (c != 0) n++;
    }
    return n;
  }
}
