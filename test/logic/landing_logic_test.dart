// Test della logica del fallo (LandingLogic) con maschere sintetiche (niente telefono, niente rete).
// Si lanciano con:  flutter test
// Griglia e rilevamenti di prova: vedi test/helpers/fake_detections.dart.

import 'package:flutter_test/flutter_test.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/logic/frame_report.dart';
import 'package:landing_detector/logic/landing_logic.dart';
import 'package:landing_detector/logic/zone_state.dart';

import '../helpers/fake_detections.dart';

void main() {
  // ------------------------------------------------------------------------------------------
  // Calibrazione della zona
  // ------------------------------------------------------------------------------------------

  test('all\'avvio la logica è in calibrazione', () {
    expect(LandingLogic().zoneState, ZoneState.calibrating);
  });

  test('calibrazione: la mediana ignora un giocatore che passa sopra la zona', () {
    final logic = LandingLogic();
    // In 1 frame su 3 un giocatore "buca" la zona (colonne 8..11, righe 10..14).
    final holed = det('forbidden_area', 0.7, rectWithHole([0, 10, 19, 19], [8, 10, 11, 14]));
    final reports = calibrate(logic, (i) => [i % 3 == 0 ? holed : zone]);

    expect(reports.last.zoneState, ZoneState.proposal);
    logic.confirmZone();
    expect(logic.zoneState, ZoneState.active);
    expect(logic.displayZoneCells, 10 * w); // zona intera, senza buco
    expect(logic.isZoneCell(9, 12), isTrue);
  });

  test('calibrazione: i frame senza zona non la cancellano (non votano)', () {
    final logic = LandingLogic();
    final reports = calibrate(logic, (i) => i % 3 != 0 ? [zone] : []); // zona vista in 2 frame su 3
    expect(reports.last.zoneState, ZoneState.proposal);
    expect(logic.displayZoneCells, 10 * w);
  });

  test('calibrazione: zona vista in troppo pochi frame → nuovo tentativo automatico', () {
    final logic = LandingLogic();
    final reports = calibrate(logic, (i) => i < kCalibMinFrames - 1 ? [zone] : [groundInZone]);
    expect(reports.last.zoneState, ZoneState.calibrating);
    expect(logic.failedAttempts, 1);
    expect(logic.zoneText, contains('non trovata'));
  });

  test('camera coperta dopo pochi frame → nessuna proposta (meno della metà dei frame)', () {
    final logic = LandingLogic();
    // Zona vista nei primi 8 frame (≥ kCalibMinFrames), poi camera coperta: 8/25 < 50%.
    final reports = calibrate(logic, (i) => i < 8 ? [zone] : [groundInZone]);
    expect(reports.any((r) => r.zoneState == ZoneState.proposal), isFalse);
    expect(logic.failedAttempts, 1);
  });

  test('dopo un tentativo fallito, la calibrazione riesce quando la zona torna visibile', () {
    final logic = LandingLogic();
    calibrate(logic, (_) => [groundInZone]); // 3 s senza zona: tentativo fallito
    expect(logic.failedAttempts, 1);
    final t1 = DateTime(2026, 1, 1, 12, 0, 10);
    for (var i = 0; i <= 24; i++) {
      logic.process([zone], now: t1.add(Duration(milliseconds: 125 * i)));
    }
    expect(logic.zoneState, ZoneState.proposal);
  });

  test('zona mai trovata per kMaxCalibAttempts tentativi → analisi ferma', () {
    final logic = LandingLogic();
    final t0 = DateTime(2026, 1, 1, 12);
    // Camera coperta (nessun rilevamento), telefono fermo: 8 frame/s per molto tempo.
    var i = 0;
    while (logic.zoneState == ZoneState.calibrating && i < 1000) {
      logic.process([], now: t0.add(Duration(milliseconds: 125 * i++)));
    }
    expect(logic.zoneState, ZoneState.gaveUp);
    expect(logic.failedAttempts, kMaxCalibAttempts);
    // Circa kMaxCalibAttempts × kCalibDuration (15 s), non oltre.
    expect(i * 125, lessThan(kMaxCalibAttempts * kCalibDuration.inMilliseconds + 1000));
    expect(logic.zoneText, contains('ANALISI FERMA'));
    // Ferma: anche se ora arrivasse la zona, non succede nulla finché non si riprova.
    expect(logic.process([zone, groundInZone], now: t0.add(const Duration(minutes: 1))).landing, isFalse);
    expect(logic.zoneState, ZoneState.gaveUp);
    // "Riprova" = startCalibration: si riparte da zero.
    logic.startCalibration();
    expect(logic.zoneState, ZoneState.calibrating);
    expect(logic.failedAttempts, 0);
  });

  test('telefono mai fermo (in tasca mentre si cammina) → analisi ferma dopo kMaxCalibTime', () {
    final logic = LandingLogic();
    final t0 = DateTime(2026, 1, 1, 12);
    final steps = kMaxCalibTime.inMilliseconds ~/ 125;
    for (var i = 0; i < steps; i++) {
      logic.process([], now: t0.add(Duration(milliseconds: 125 * i)), still: false);
    }
    expect(logic.zoneState, ZoneState.calibrating); // appena prima del limite
    expect(logic.failedAttempts, 0); // in attesa: i tentativi non vengono contati
    logic.process([], now: t0.add(kMaxCalibTime), still: false);
    expect(logic.zoneState, ZoneState.gaveUp);
  });

  test('ricalibrazione senza nessun rilevamento → nessuna proposta (non riusa la zona vecchia)', () {
    final logic = LandingLogic();
    calibrate(logic, (_) => [zone]);
    logic.confirmZone();
    logic.startCalibration();
    final reports = calibrate(logic, (_) => []); // la rete non vede niente per 3 s
    expect(reports.last.zoneState, ZoneState.calibrating);
    expect(logic.failedAttempts, 1);
    expect(logic.displayZoneCells, 0);
  });

  test('calibrazione: finché il telefono si muove non parte', () {
    final logic = LandingLogic();
    final t0 = DateTime(2026, 1, 1, 12);
    // 4 s di frame con la zona ma telefono in movimento: niente proposta.
    for (var i = 0; i <= 32; i++) {
      logic.process([zone], now: t0.add(Duration(milliseconds: 125 * i)), still: false);
    }
    expect(logic.zoneState, ZoneState.calibrating);
    expect(logic.zoneText, contains('attesa'));
    // Telefono fermo: dopo kCalibDuration arriva la proposta.
    final t1 = t0.add(const Duration(seconds: 5));
    for (var i = 0; i <= 24; i++) {
      logic.process([zone], now: t1.add(Duration(milliseconds: 125 * i)));
    }
    expect(logic.zoneState, ZoneState.proposal);
  });

  test('movimento durante la calibrazione → i voti raccolti prima vengono buttati', () {
    final logic = LandingLogic();
    final t0 = DateTime(2026, 1, 1, 12);
    final zoneA = zone; // righe 10..19 (posizione vecchia della camera)
    final zoneB = det('forbidden_area', 0.7, rectMask(0, 0, 19, 9)); // righe 0..9 (posizione nuova)
    var t = t0;
    void frame(YOLOResult z, {bool still = true}) {
      logic.process([z], now: t, still: still);
      t = t.add(const Duration(milliseconds: 125));
    }

    for (var i = 0; i < 16; i++) {
      frame(zoneA); // 2 s con la zona A
    }
    frame(zoneB, still: false); // il telefono viene spostato
    for (var i = 0; i <= 24; i++) {
      frame(zoneB); // 3 s fermo nella posizione nuova
    }
    expect(logic.zoneState, ZoneState.proposal);
    expect(logic.isDisplayZoneCell(0, 5), isTrue); // zona B
    expect(logic.isDisplayZoneCell(0, 15), isFalse); // niente residui della zona A
  });

  test('durante calibrazione e proposta non si rilevano landing', () {
    final logic = LandingLogic();
    final reports = calibrate(logic, (_) => [zone, groundInZone]);
    expect(reports.any((r) => r.landing || r.alarm), isFalse);
    expect(logic.zoneState, ZoneState.proposal);
    // Zona proposta ma non ancora confermata: ancora niente landing.
    expect(logic.process([groundInZone]).landing, isFalse);
    logic.confirmZone();
    expect(logic.process([groundInZone]).landing, isTrue);
  });

  test('zona attiva: la rete non la modifica più', () {
    final logic = activeLogic();
    final other = det('forbidden_area', 0.9, rectMask(0, 0, 19, 5)); // zona "diversa" vista dalla rete
    for (var i = 0; i < 10; i++) {
      logic.process([other]);
    }
    expect(logic.displayZoneCells, 10 * w);
    expect(logic.isZoneCell(5, 2), isFalse);
  });

  test('griglia diversa (telefono ruotato) a zona attiva → ricalibrazione', () {
    final logic = activeLogic();
    final rotated = det('carrier_ground', 0.5, rectMask(0, 0, 14, 29, gw: 15, gh: 30));
    logic.process([rotated]);
    expect(logic.zoneState, ZoneState.calibrating);
  });

  test('ricalibra: la zona precedente viene scartata', () {
    final logic = activeLogic();
    logic.startCalibration();
    expect(logic.zoneState, ZoneState.calibrating);
    expect(logic.process([groundInZone]).landing, isFalse);
  });

  // ------------------------------------------------------------------------------------------
  // Piedi e punteggio (con zona già attiva)
  // ------------------------------------------------------------------------------------------

  test('piedi a terra dentro la zona → landing e allarme al 3° frame', () {
    final logic = activeLogic();
    final r1 = logic.process([groundInZone]);
    final r2 = logic.process([groundInZone]);
    final r3 = logic.process([groundInZone]);

    expect(r1.landing, isTrue);
    expect(r1.feetInZone, greaterThanOrEqualTo(feetMinCells(w, h)));
    expect([r1.alarm, r2.alarm, r3.alarm], [false, false, true]);
    expect(r3.score, 3);
  });

  test('l\'allarme non si ripete finché il punteggio non torna a 0', () {
    final logic = activeLogic();
    final alarms = <bool>[];
    for (var i = 0; i < 8; i++) {
      alarms.add(logic.process([groundInZone]).alarm);
    }
    expect(alarms.where((a) => a).length, 1);
    expect(logic.score, kScoreMax); // il punteggio non supera il tetto

    // Svuota il punteggio (frame senza landing), poi un nuovo landing fa suonare di nuovo.
    for (var i = 0; i < kScoreMax; i++) {
      logic.process([]);
    }
    expect(logic.score, 0);
    final again = [
      for (var i = 0; i < 3; i++) logic.process([groundInZone]).alarm,
    ];
    expect(again.last, isTrue);
  });

  test('prospettiva: busto sopra la zona ma piedi fuori → NON è landing', () {
    // Zona in alto nell'immagine (righe 0..9, lontana), giocatore davanti (righe 5..19):
    // il busto copre la zona, i piedi (righe 17..19) no.
    final logic = activeLogic(det('forbidden_area', 0.7, rectMask(0, 0, 19, 9)));
    final inFront = det('carrier_ground', 0.6, rectMask(8, 5, 11, 19));
    final r = logic.process([inFront]);
    expect(r.landing, isFalse);
    expect(r.feetCells, greaterThan(0));
    expect(r.feetInZone, 0);
  });

  // Zona solo nella metà sinistra in basso (colonne 0..9, righe 10..19), per i test sulla frazione.
  final leftZone = det('forbidden_area', 0.7, rectMask(0, 10, 9, 19));

  test('un piede dentro e uno fuori (~50%) → landing', () {
    // Giocatore colonne 8..11: piedi (righe 13..14) metà dentro (colonne 8, 9), metà fuori.
    final r = activeLogic(leftZone).process([groundInZone]);
    expect(r.feetInZone, 4);
    expect(r.feetCells, 8);
    expect(r.landing, isTrue);
  });

  test('pochi piedi nella zona rispetto al totale → landing (kFeetMinFraction = 0)', () {
    // Giocatore largo (colonne 8..19): 4 celle nella zona su 24 (17%), sopra la soglia.
    final wide = det('carrier_ground', 0.7, rectMask(8, 5, 19, 14));
    final r = activeLogic(leftZone).process([wide]);
    expect(r.feetInZone, 4);
    expect(r.feetCells, 24);
    expect(r.landing, isTrue);
  });

  // ------------------------------------------------------------------------------------------
  // Soglia dei piedi in pixel del frame (kFeetMinAreaPx), uguale con ogni griglia
  // ------------------------------------------------------------------------------------------

  test('soglia dei piedi: stessa area dell\'immagine con ogni griglia', () {
    expect(feetMinCells(160, 120), 3); // telefono orizzontale: 4x4 pixel per cella
    expect(feetMinCells(120, 160), 3); // telefono verticale
    expect(feetMinCells(160, 90), 3); // video 16:9 nel replay
    expect(feetMinCells(320, 240), 12); // PC a 1280: celle di 2x2 pixel, 4 volte tante
    expect(feetMinCells(320, 180), 12);
    expect(feetMinCells(w, h), 1); // griglia finta 20x20 dei test: almeno 1 cella
  });

  // Zona nella metà sinistra in basso e giocatore basso (piedi = ultime 2 righe) che la tocca
  // solo con il bordo: [inCols] colonne dentro la zona. Griglia gw x gh, coordinate scalate.
  FrameReport edgeCase(int gw, int gh, int inCols) {
    final k = gw ~/ 160; // 1 al telefono, 2 al PC
    final zone = det('forbidden_area', 0.7, rectMask(0, 60 * k, 80 * k - 1, gh - 1, gw: gw, gh: gh));
    final player = det('carrier_ground', 0.7, rectMask(80 * k - inCols, 90 * k, 100 * k, 100 * k - 1, gw: gw, gh: gh));
    return activeLogic(zone).process([player]);
  }

  test('griglia del telefono: 2 celle nella zona → NO, 4 celle → landing', () {
    // Giocatore alto 10 righe → piedi 2 righe; 1 colonna dentro = 2 celle (rumore del bordo).
    final small = edgeCase(160, 120, 1);
    expect(small.feetInZone, 2);
    expect(small.landing, isFalse);
    final enough = edgeCase(160, 120, 2);
    expect(enough.feetInZone, 4);
    expect(enough.landing, isTrue);
  });

  test('griglia del PC (320x240): stessa porzione di immagine, stessa decisione', () {
    // Stessa scena con celle grandi la metà: le celle sono 4 volte tante, la soglia pure.
    final small = edgeCase(320, 240, 2);
    expect(small.feetInZone, 2 * 3); // 2 colonne x 3 righe di piedi (20 righe x 15%)
    expect(small.landing, isFalse);
    final enough = edgeCase(320, 240, 4);
    expect(enough.feetInZone, 4 * 3);
    expect(enough.landing, isTrue);
  });

  test('zona attiva ma telefono in movimento → rilevamento in pausa', () {
    final logic = activeLogic();
    final r = logic.process([groundInZone], still: false);
    expect(r.landing, isFalse);
    expect(r.still, isFalse);
    expect(logic.process([groundInZone]).landing, isTrue); // di nuovo fermo
  });

  test('carrier_jump sopra la zona → NON è landing', () {
    final jump = det('carrier_jump', 0.9, rectMask(8, 5, 11, 14));
    expect(activeLogic().process([jump]).landing, isFalse);
  });

  test('un solo portatore: vince la confidenza più alta', () {
    // jump 0.6 batte ground 0.35 (il caso visto nel test a 960) → nessun landing.
    final ground = det('carrier_ground', 0.35, rectMask(8, 5, 11, 14));
    final jump = det('carrier_jump', 0.6, rectMask(2, 5, 5, 14));
    final r = activeLogic().process([ground, jump]);
    expect(r.carrier?.className, 'carrier_jump');
    expect(r.landing, isFalse);
  });

  test('portatore sotto la confidenza minima → ignorato', () {
    final weak = det('carrier_ground', kCarrierMinConf - 0.01, rectMask(8, 5, 11, 14));
    final r = activeLogic().process([weak]);
    expect(r.carrier, isNull);
    expect(r.landing, isFalse);
  });

  test('gioco in vista (ritmo massimo): portatore o palla, anche durante un passaggio', () {
    FrameReport one(String cls, double conf) => activeLogic().process([det(cls, conf, rectMask(8, 5, 11, 14))]);
    expect(one('carrier_jump', 0.6).playInSight, isTrue);
    expect(activeLogic().process([]).playInSight, isFalse);
    // Passaggio: palla in volo, nessun portatore → si resta in azione, ma non è un landing.
    final pass = one('ball', kBallMinConf);
    expect(pass.carrier, isNull);
    expect(pass.playInSight, isTrue);
    expect(pass.landing, isFalse);
    expect(one('ball', kBallMinConf - 0.01).playInSight, isFalse);
    expect(one('forbidden_area', 0.9).playInSight, isFalse);
  });

  test('ricalibrazione quando la camera è stata spostata (moved)', () {
    final logic = activeLogic();
    logic.process([groundInZone], moved: true);
    expect(logic.zoneState, ZoneState.calibrating);
  });

  // ------------------------------------------------------------------------------------------
  // Disegno a mano della zona
  // ------------------------------------------------------------------------------------------

  test('disegno: correggere la proposta e confermarla', () {
    final logic = LandingLogic();
    calibrate(logic, (_) => [zone]); // proposta: righe 10..19
    logic.startEditing(fallbackW: 99, fallbackH: 99); // griglia già nota: il fallback non si usa
    expect(logic.zoneState, ZoneState.editing);
    expect(logic.gridW, w);
    expect(logic.displayZoneCells, 10 * w); // si parte dalla proposta
    logic.brush(const Offset(0, 15.5), const Offset(20, 15.5), 0.6, add: false); // cancella la riga 15
    expect(logic.displayZoneCells, 9 * w);
    expect(logic.process([zone, groundInZone]).landing, isFalse); // durante il disegno: pausa
    expect(logic.confirmEditing(), isTrue);
    expect(logic.zoneState, ZoneState.active);
    expect(logic.isZoneCell(5, 15), isFalse);
    expect(logic.isZoneCell(5, 16), isTrue);
  });

  test('disegno: Traccia bordo sostituisce la zona', () {
    final logic = activeLogic();
    logic.startEditing(fallbackW: w, fallbackH: h);
    expect(logic.traceOutline(const [Offset(0, 0), Offset(10, 0), Offset(10, 5), Offset(0, 5)]), isTrue);
    expect(logic.displayZoneCells, 10 * 5);
    expect(logic.traceOutline(const [Offset(3, 3), Offset(3.2, 3.1), Offset(3.1, 3.3)]), isFalse); // minuscolo
    expect(logic.displayZoneCells, 10 * 5); // non cambia
  });

  test('disegno: zona vuota non si conferma; Annulla torna a prima', () {
    final logic = activeLogic();
    logic.startEditing(fallbackW: w, fallbackH: h);
    logic.brush(const Offset(-5, 15), const Offset(25, 15), 6, add: false); // cancella tutto
    expect(logic.confirmEditing(), isFalse);
    expect(logic.zoneState, ZoneState.editing);
    logic.cancelEditing();
    expect(logic.zoneState, ZoneState.active);
    expect(logic.displayZoneCells, 10 * w); // la zona di prima è intatta
  });

  test('disegno da analisi ferma: griglia di riserva; Annulla → calibrazione', () {
    final logic = LandingLogic();
    final t0 = DateTime(2026, 1, 1, 12);
    for (var i = 0; logic.zoneState != ZoneState.gaveUp && i < 1000; i++) {
      logic.process([], now: t0.add(Duration(milliseconds: 125 * i)));
    }
    logic.startEditing(fallbackW: 12, fallbackH: 16);
    expect(logic.zoneState, ZoneState.editing);
    expect((logic.gridW, logic.gridH), (12, 16));
    expect(logic.displayZoneCells, 0); // si parte da vuota
    logic.cancelEditing();
    expect(logic.zoneState, ZoneState.calibrating);
  });

  test('disegno: un movimento non lo interrompe, un cambio di griglia sì', () {
    final logic = activeLogic();
    logic.startEditing(fallbackW: w, fallbackH: h);
    logic.process([groundInZone], moved: true);
    expect(logic.zoneState, ZoneState.editing);
    final rotated = det('carrier_ground', 0.5, rectMask(0, 0, 14, 29, gw: 15, gh: 30));
    logic.process([rotated]);
    expect(logic.zoneState, ZoneState.calibrating);
  });

  test('disegno annullato dopo che la camera è stata spostata → ricalibrazione, non la zona vecchia', () {
    final logic = activeLogic();
    logic.startEditing(fallbackW: w, fallbackH: h);
    logic.process([groundInZone], moved: true); // treppiede urtato durante il disegno
    logic.cancelEditing();
    expect(logic.zoneState, ZoneState.calibrating);
  });

  test('disegno annullato senza movimenti → si torna alla zona di prima', () {
    final logic = activeLogic();
    logic.startEditing(fallbackW: w, fallbackH: h);
    logic.process([groundInZone]);
    logic.cancelEditing();
    expect(logic.zoneState, ZoneState.active);
  });

  test('calibrazione: i frame senza maschere prima della zona contano per la regola del 50%', () {
    // 2.5 s senza nessuna maschera (camera buia), poi la zona negli ultimi 5 frame: prima
    // veniva proposta (i frame senza maschere sparivano dal conteggio: "vista in 5/5"); ora
    // è vista in 5/25 frame → nuovo tentativo.
    final logic = LandingLogic();
    final reports = calibrate(logic, (i) => i < 20 ? <YOLOResult>[] : [zone]);
    expect(reports.any((r) => r.zoneState == ZoneState.proposal), isFalse);
    expect(logic.failedAttempts, 1);
  });
}
