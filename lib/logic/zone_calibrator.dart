// Calibrazione della zona proibita: voto a maggioranza cella per cella. Dart puro.

import 'dart:typed_data'; // Uint8List/Uint16List: array contigui, come std::vector<uint8_t>

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/logic/mask_grid.dart';

/// Raccoglie le maschere di forbidden_area durante la calibrazione e ne calcola la mediana
/// cella per cella.
///
/// Per valori 0/1 la mediana è un voto a maggioranza: una cella è zona se era dentro la
/// maschera in PIÙ DELLA METÀ dei frame in cui la rete ha visto la zona. Così un giocatore che
/// passa sopra la zona per pochi frame (e ci fa un "buco") non cambia il risultato.
/// I frame in cui la rete NON vede la zona non votano: contano solo per la statistica.
/// Basta un contatore per cella (non serve salvare i frame), come un istogramma.
class ZoneCalibrator {
  int _w = 0;
  int _h = 0;
  Uint16List _votes = Uint16List(0); // per cella: in quanti frame era dentro la zona
  int framesSeen = 0; // frame analizzati durante la calibrazione
  int framesWithZone = 0; // di questi, quanti con forbidden_area sopra kZoneMinConf

  int get width => _w;
  int get height => _h;

  /// Ricomincia da zero su una griglia w x h (array piatto: cella (x, y) → indice y * w + x).
  void reset(int w, int h) {
    _w = w;
    _h = h;
    _votes = Uint16List(w * h);
    framesSeen = 0;
    framesWithZone = 0;
  }

  /// Aggiunge un frame. [zoneMasks] = maschere di forbidden_area di questo frame (anche più di una).
  void addFrame(List<MaskGrid> zoneMasks) {
    framesSeen++;
    if (zoneMasks.isEmpty || _w == 0) return;
    // Unione delle zone del frame: una cella vota una sola volta anche se è in due maschere.
    final inside = Uint8List(_w * _h);
    for (final mask in zoneMasks) {
      if (mask.h != _h || mask.w != _w) continue; // griglia diversa: ignora
      for (var i = 0; i < inside.length; i++) {
        if (mask.cells[i] != 0) inside[i] = 1; // stessa griglia: stesso indice y * w + x
      }
    }
    for (var i = 0; i < inside.length; i++) {
      _votes[i] += inside[i];
    }
    framesWithZone++;
  }

  /// La cella ha la maggioranza dei voti finora (per mostrare la calibrazione in corso).
  bool isMajority(int x, int y) {
    if (framesWithZone == 0 || x < 0 || y < 0 || x >= _w || y >= _h) return false;
    return _votes[y * _w + x] * 2 > framesWithZone;
  }

  /// Zona finale (1 = zona, 0 = fuori), oppure null se la rete non l'ha vista abbastanza.
  Uint8List? result() {
    if (framesWithZone < kCalibMinFrames) return null;
    if (framesWithZone < kCalibMinSeenFraction * framesSeen) return null;
    final zone = Uint8List(_w * _h);
    var cells = 0;
    for (var i = 0; i < zone.length; i++) {
      if (_votes[i] * 2 > framesWithZone) {
        zone[i] = 1;
        cells++;
      }
    }
    return cells == 0 ? null : zone;
  }
}
