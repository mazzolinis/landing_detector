// Logica del fallo (Dart puro: nessun widget, quindi si può testare senza telefono).
//
// Per ogni frame analizzato LandingLogic.process():
//   - aggiorna la calibrazione della zona proibita (macchina a stati, vedi ZoneState);
//   - a zona attiva decide se il frame è un landing (piedi di carrier_ground nella zona);
//   - aggiorna il punteggio mobile e dice se deve suonare l'allarme.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/logic/frame_report.dart';
import 'package:landing_detector/logic/mask_grid.dart';
import 'package:landing_detector/logic/zone_calibrator.dart';
import 'package:landing_detector/logic/zone_grid.dart';
import 'package:landing_detector/logic/zone_state.dart';

/// Celle dei piedi che devono stare nella zona su una griglia [gridW] x [gridH]: la soglia
/// kFeetMinAreaPx (in pixel² del frame di riferimento) divisa per l'area di una cella.
/// Griglia 160x120 → 3 celle; 320x240 → 12. Almeno 1 cella anche sulle griglie molto grosse.
int feetMinCells(int gridW, int gridH) {
  final longSide = math.max(gridW, gridH);
  if (longSide == 0) return 1;
  final cellPx = kRefFrameLongSide / longSide; // lato di una cella in pixel di riferimento
  return math.max(1, (kFeetMinAreaPx / (cellPx * cellPx)).round());
}

/// Contiene lo stato che sopravvive tra un frame e l'altro: zona proibita e punteggio.
/// La decisione "landing sì/no" invece usa solo il frame corrente (analisi a frame singolo).
class LandingLogic {
  ZoneState _state = ZoneState.calibrating; // all'avvio si calibra subito
  final ZoneCalibrator _calib = ZoneCalibrator();
  DateTime? _calibStart; // istante del primo frame della calibrazione in corso
  bool _waitingStill = false; // calibrazione ferma in attesa che il telefono sia fermo
  int _failedAttempts = 0; // tentativi di calibrazione falliti (zona non trovata) di fila
  String _lastFailure = ''; // statistica dell'ultimo tentativo fallito, per log e schermo
  DateTime? _calibSequenceStart; // primo frame dell'intera calibrazione (tutti i tentativi)

  // Zona di riferimento (attiva) o proposta: 1 = zona, salvata riga per riga in un array
  // piatto (cella (x, y) → indice y * _gridW + x), come in C/C++.
  Uint8List? _zone;
  Uint8List? _proposal;
  Uint8List? _edit; // zona in corso di disegno (stato editing)
  ZoneState _stateBeforeEdit = ZoneState.calibrating; // dove tornare se il disegno è annullato
  bool _movedWhileEditing = false; // camera spostata durante il disegno: la zona di prima non vale più
  int _gridW = 0;
  int _gridH = 0;

  int _score = 0;
  bool _armed = true; // l'allarme può suonare (si riarma quando il punteggio torna a 0)

  int get score => _score;
  ZoneState get zoneState => _state;
  int get failedAttempts => _failedAttempts;

  // Per l'overlay: dimensioni della griglia corrente.
  int get gridW => _gridW;
  int get gridH => _gridH;

  /// La cella è nella zona ATTIVA (l'unica che conta per il landing).
  bool isZoneCell(int x, int y) {
    final zone = _zone;
    if (_state != ZoneState.active || zone == null) return false;
    if (x < 0 || y < 0 || x >= _gridW || y >= _gridH) return false;
    return zone[y * _gridW + x] == 1;
  }

  /// La cella va disegnata come zona: attiva, proposta o calibrazione in corso.
  bool isDisplayZoneCell(int x, int y) {
    if (x < 0 || y < 0 || x >= _gridW || y >= _gridH) return false;
    switch (_state) {
      case ZoneState.active:
        return _zone![y * _gridW + x] == 1;
      case ZoneState.proposal:
        return _proposal![y * _gridW + x] == 1;
      case ZoneState.calibrating:
        return _calib.isMajority(x, y);
      case ZoneState.gaveUp:
        return false;
      case ZoneState.editing:
        return _edit![y * _gridW + x] == 1;
    }
  }

  /// Celle della zona mostrata (attiva, proposta o maggioranza della calibrazione in corso).
  int get displayZoneCells {
    var n = 0;
    for (var y = 0; y < _gridH; y++) {
      for (var x = 0; x < _gridW; x++) {
        if (isDisplayZoneCell(x, y)) n++;
      }
    }
    return n;
  }

  /// Descrizione della zona per log e schermo.
  String get zoneText {
    switch (_state) {
      case ZoneState.calibrating:
        final attempt = _failedAttempts == 0
            ? ''
            : ' tentativo ${_failedAttempts + 1}/$kMaxCalibAttempts (precedente: zona non trovata, $_lastFailure)';
        if (_waitingStill) return 'zona: calibrazione$attempt in attesa che il telefono sia fermo';
        if (_calib.framesSeen == 0) return 'zona: calibrazione$attempt';
        return 'zona: calibrazione$attempt (vista in ${_calib.framesWithZone}/${_calib.framesSeen} frame)';
      case ZoneState.proposal:
        return 'zona: proposta $displayZoneCells celle, da confermare '
            '(vista in ${_calib.framesWithZone}/${_calib.framesSeen} frame)';
      case ZoneState.active:
        return 'zona: attiva $displayZoneCells celle';
      case ZoneState.gaveUp:
        final why = _failedAttempts >= kMaxCalibAttempts
            ? '$_failedAttempts tentativi'
            : '${kMaxCalibTime.inSeconds} s senza telefono fermo';
        return 'zona: non trovata ($why) — ANALISI FERMA';
      case ZoneState.editing:
        return 'zona: disegno a mano $displayZoneCells celle';
    }
  }

  /// Avvia (o riavvia) la calibrazione: la zona precedente viene scartata.
  /// Il cronometro parte dal primo frame analizzato dopo questa chiamata.
  void startCalibration() {
    _state = ZoneState.calibrating;
    _calibStart = null;
    _waitingStill = false; // il messaggio "tieni fermo" torna solo se il prossimo frame è in movimento
    _zone = null;
    _proposal = null;
    _edit = null;
    _gridW = 0; // la griglia verrà presa dal primo frame con maschere
    _gridH = 0;
    _calib.reset(0, 0); // svuota i voti della calibrazione precedente
    _failedAttempts = 0;
    _lastFailure = '';
    _calibSequenceStart = null;
  }

  /// L'utente conferma la zona proposta: diventa il riferimento fisso.
  void confirmZone() {
    if (_state != ZoneState.proposal) return;
    _zone = _proposal;
    _proposal = null;
    _state = ZoneState.active;
  }

  /// Imposta direttamente una zona attiva (celle 0/1 su una griglia w x h).
  /// La usano la conferma del disegno a mano e i test.
  void setZone(Uint8List cells, int w, int h) {
    assert(cells.length == w * h);
    _zone = cells;
    _proposal = null;
    _edit = null;
    _gridW = w;
    _gridH = h;
    _state = ZoneState.active;
  }

  // --- Disegno a mano ---

  /// Inizia il disegno partendo dalla zona che si vede adesso (attiva, proposta o calibrazione in
  /// corso), oppure da una zona vuota. [fallbackW] x [fallbackH] = griglia da usare se non se ne
  /// conosce ancora una (nessuna maschera ricevuta, es. dopo "analisi ferma").
  void startEditing({required int fallbackW, required int fallbackH}) {
    if (_state == ZoneState.editing) return;
    if (_gridW == 0 || _gridH == 0) {
      _gridW = fallbackW;
      _gridH = fallbackH;
    }
    final start = Uint8List(_gridW * _gridH);
    for (var y = 0; y < _gridH; y++) {
      for (var x = 0; x < _gridW; x++) {
        if (isDisplayZoneCell(x, y)) start[y * _gridW + x] = 1;
      }
    }
    _edit = start;
    _movedWhileEditing = false;
    _stateBeforeEdit = _state;
    _state = ZoneState.editing;
  }

  /// "Traccia bordo": il bordo disegnato col dito ([outline], coordinate di griglia) viene chiuso e
  /// riempito, e sostituisce la zona in disegno. false se il bordo non racchiude nessuna cella.
  bool traceOutline(List<Offset> outline) {
    if (_state != ZoneState.editing) return false;
    final filled = fillPolygon(outline, _gridW, _gridH);
    if (!filled.contains(1)) return false;
    _edit = filled;
    return true;
  }

  /// Pennello "Aggiungi" ([add] = true) o "Cancella" da [from] a [to] (coordinate di griglia).
  void brush(Offset from, Offset to, double radiusCells, {required bool add}) {
    if (_state != ZoneState.editing) return;
    paintStroke(_edit!, _gridW, _gridH, from, to, radiusCells, add ? 1 : 0);
  }

  /// La zona disegnata diventa il riferimento fisso. false se è vuota (resta in disegno).
  bool confirmEditing() {
    final edit = _edit;
    if (_state != ZoneState.editing || edit == null || !edit.contains(1)) return false;
    setZone(edit, _gridW, _gridH);
    return true;
  }

  /// Annulla il disegno: si torna alla zona attiva o proposta di prima, altrimenti si calibra.
  /// Se durante il disegno la camera è stata spostata, la zona di prima non vale più: si calibra.
  void cancelEditing() {
    if (_state != ZoneState.editing) return;
    _edit = null;
    if (_movedWhileEditing) {
      startCalibration();
    } else if (_stateBeforeEdit == ZoneState.active && _zone != null) {
      _state = ZoneState.active;
    } else if (_stateBeforeEdit == ZoneState.proposal && _proposal != null) {
      _state = ZoneState.proposal;
    } else {
      startCalibration();
    }
  }

  /// Analizza i rilevamenti di un frame.
  /// [now] si può passare nei test per simulare il tempo; [still] = telefono fermo (giroscopio);
  /// [moved] = è appena finito un movimento che ha spostato la camera (vedi kMovedAngleDeg).
  FrameReport process(List<YOLOResult> results, {DateTime? now, bool still = true, bool moved = false}) {
    now ??= DateTime.now(); // "??=" assegna solo se è null

    // 1. Un solo portatore per frame: quello con la confidenza più alta.
    YOLOResult? carrier;
    for (final r in results) {
      final isCarrier = r.className == 'carrier_ground' || r.className == 'carrier_jump';
      if (isCarrier && r.confidence >= kCarrierMinConf) {
        if (carrier == null || r.confidence > carrier.confidence) carrier = r;
      }
    }

    // La palla non entra nella decisione del fallo: dice solo che c'è gioco (ritmo di analisi).
    final ballSeen = results.any((r) => r.className == 'ball' && r.confidence >= kBallMinConf);

    // 2. Zona proibita.
    final zoneMasks = [
      for (final r in results)
        // "?" davanti: l'elemento si aggiunge solo se non è null (rilevamento senza maschera).
        if (r.className == 'forbidden_area' && r.confidence >= kZoneMinConf) ?MaskGrid.of(r),
    ];
    final grid = _gridOf(results); // griglia delle maschere di questo frame (null se nessuna)

    // Camera spostata a zona proposta/attiva → la zona non vale più → ricalibra. Due segnali:
    //  - l'IMU: un movimento è finito con la camera ruotata o è stato forte (non una vibrazione);
    //  - la griglia delle maschere è cambiata (telefono girato tra verticale e orizzontale).
    //    A zona attiva arrivano solo le maschere dei portatori: senza portatori in vista la
    //    griglia non si vede, ma una rotazione di 90° è comunque un movimento forte per l'IMU.
    final hasZone = _state == ZoneState.active || _state == ZoneState.proposal;
    final gridChanged = grid != null && (grid.$1 != _gridW || grid.$2 != _gridH);
    if (hasZone && (moved || gridChanged)) {
      startCalibration();
    }
    // Durante il disegno i movimenti non contano (la zona si disegna su ciò che si vede ora),
    // ma un cambio di griglia sì: la zona disegnata non avrebbe più senso → si ricalibra.
    // Un movimento si ricorda: se poi il disegno viene annullato, non si torna alla zona di prima.
    if (_state == ZoneState.editing && moved) _movedWhileEditing = true;
    if (_state == ZoneState.editing && gridChanged) {
      startCalibration();
    }

    if (_state == ZoneState.calibrating) {
      if (grid != null && (grid.$1 != _gridW || grid.$2 != _gridH)) {
        // Primo frame con maschere, oppure rotazione durante la calibrazione (c'era già una
        // griglia): si riparte su questa griglia; con la rotazione riparte anche il cronometro.
        // Al primo frame con maschere i frame già analizzati senza maschere restano nel conteggio
        // (il cronometro è partito da loro): altrimenti una zona vista solo negli ultimi frame del
        // tentativo passerebbe la regola "vista in almeno metà dei frame".
        final rotated = _gridW != 0;
        final framesBefore = _calib.framesSeen;
        _gridW = grid.$1;
        _gridH = grid.$2;
        _calib.reset(_gridW, _gridH);
        if (rotated) {
          _calibStart = now;
        } else {
          _calib.framesSeen = framesBefore;
        }
      }
      _calibSequenceStart ??= now;
      if (!still) {
        // Il telefono si muove: i frame non descrivono la posizione finale della camera.
        // Si buttano i voti raccolti e si riparte da zero appena il telefono è fermo.
        _waitingStill = true;
        _calib.reset(_gridW, _gridH);
        _calibStart = null;
      } else {
        _waitingStill = false;
        _calibStart ??= now;
        _calib.addFrame(zoneMasks);
        if (now.difference(_calibStart!) >= kCalibDuration) {
          final zone = _calib.result();
          if (zone == null) {
            // Zona non trovata (camera coperta, area non inquadrata, rete incerta):
            // nuovo tentativo automatico, senza chiedere nulla all'utente.
            _failedAttempts++;
            _lastFailure = 'vista in ${_calib.framesWithZone}/${_calib.framesSeen} frame';
            _calib.reset(_gridW, _gridH);
            _calibStart = now;
          } else {
            _proposal = zone;
            _state = ZoneState.proposal;
          }
        }
      }
    }
    // Troppi tentativi falliti, o troppo tempo in calibrazione: ci si arrende (l'interfaccia
    // spegne la camera). Così l'app partita per errore (in tasca) non scalda il telefono.
    if (_state == ZoneState.calibrating &&
        (_failedAttempts >= kMaxCalibAttempts || now.difference(_calibSequenceStart ?? now) >= kMaxCalibTime)) {
      _state = ZoneState.gaveUp;
    }
    // A zona attiva le rilevazioni di forbidden_area non servono: la rete non tocca il riferimento.

    // 3. Piedi del portatore (solo se è a terra) dentro la zona attiva.
    //    Se il telefono si muove, la zona fissa non corrisponde più all'immagine: pausa.
    var feetCells = 0;
    var feetInZone = 0;
    var feetTop = -1;
    final carrierMask = carrier == null ? null : MaskGrid.of(carrier);
    if (_state == ZoneState.active &&
        still &&
        carrier != null &&
        carrier.className == 'carrier_ground' &&
        carrierMask != null &&
        _isSameGrid(carrierMask)) {
      // Un "record" (a, b, c): restituisce più valori insieme, come std::tuple + structured binding.
      (feetCells, feetInZone, feetTop) = _countFeetInZone(carrierMask);
    }
    final landing = feetInZone >= feetMinCells(_gridW, _gridH) && feetInZone >= kFeetMinFraction * feetCells;

    // 4. Punteggio mobile e allarme.
    _score = landing ? math.min(_score + 1, kScoreMax) : math.max(_score - 1, 0);
    var alarm = false;
    if (_armed && _score >= kScoreThreshold) {
      alarm = true;
      _armed = false;
    }
    if (_score == 0) _armed = true;

    return FrameReport(
      carrier: carrier,
      ballSeen: ballSeen,
      feetCells: feetCells,
      feetInZone: feetInZone,
      feetTop: feetTop,
      zoneState: _state,
      zoneText: zoneText,
      zoneSeen: zoneMasks.isNotEmpty,
      still: still,
      landing: landing,
      score: _score,
      alarm: alarm,
    );
  }

  /// (larghezza, altezza) della griglia delle maschere del frame: tutte le maschere di un
  /// frame hanno la stessa griglia, basta la prima.
  (int, int)? _gridOf(List<YOLOResult> results) {
    for (final r in results) {
      if (MaskGrid.of(r) case final m?) return (m.w, m.h);
    }
    return null;
  }

  bool _isSameGrid(MaskGrid mask) => mask.h == _gridH && mask.w == _gridW;

  /// Conta le celle dei "piedi" (fascia più bassa della maschera del portatore) e quante
  /// di queste sono nella zona attiva. Restituisce (celle piedi, celle nella zona, prima riga).
  (int, int, int) _countFeetInZone(MaskGrid mask) {
    // Riga più alta e più bassa occupate dal giocatore.
    var top = -1;
    var bottom = -1;
    for (var y = 0; y < _gridH; y++) {
      if (mask.rowHasAny(y)) {
        if (top < 0) top = y;
        bottom = y;
      }
    }
    if (top < 0) return (0, 0, -1); // maschera vuota

    final height = bottom - top + 1;
    final feetRows = math.max(1, (height * kFeetFraction).ceil());
    final feetTop = bottom - feetRows + 1;

    var feet = 0;
    var inZone = 0;
    for (var y = feetTop; y <= bottom; y++) {
      for (var x = 0; x < _gridW; x++) {
        if (mask.at(x, y)) {
          feet++;
          if (isZoneCell(x, y)) inZone++;
        }
      }
    }
    return (feet, inZone, feetTop);
  }
}
