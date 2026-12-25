// Stato e comportamento della schermata dal vivo, separati dalla grafica.
//
// Un ChangeNotifier è un oggetto che avvisa chi lo ascolta quando cambia (come un publisher ROS
// senza messaggio: "sono cambiato, rileggimi"). La schermata (DetectionPage) si ridisegna a ogni
// notifyListeners(). Qui stanno sensori, timer, calibrazione, log, audio e disegno a mano;
// nella schermata e nei suoi widget resta solo come mostrare queste cose.

import 'dart:async'; // StreamSubscription (l'iscrizione a un flusso di eventi, come un subscriber ROS)
import 'dart:ui' show Offset;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart'; // ChangeNotifier, debugPrint
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:sensors_plus/sensors_plus.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/config/streaming_config.dart';
import 'package:landing_detector/logging/log_config.dart';
import 'package:landing_detector/logging/log_summary.dart';
import 'package:landing_detector/logic/frame_report.dart';
import 'package:landing_detector/logic/landing_logic.dart';
import 'package:landing_detector/logic/mask_grid.dart';
import 'package:landing_detector/logic/motion_monitor.dart';
import 'package:landing_detector/logic/rate_meter.dart';
import 'package:landing_detector/logic/result_watchdog.dart';
import 'package:landing_detector/logic/zone_state.dart';
import 'package:landing_detector/remote/remote_stats.dart';
import 'package:landing_detector/settings/app_settings.dart';
import 'package:landing_detector/ui/detection/grid_mapping.dart';

/// Strumenti del disegno a mano della zona.
enum BrushTool { trace, add, erase }

class DetectionController extends ChangeNotifier {
  final AppSettings settings;
  final bool useSensors; // false nei test: lì non esiste il giroscopio nativo

  /// Comandi verso la camera e la rete (codice nativo del plugin).
  final YOLOViewController yolo = YOLOViewController();
  final LandingLogic logic;

  // --- IMU (giroscopio + accelerometro) ---
  MotionMonitor _motion = MotionMonitor(); // sostituito con uno nuovo quando i sensori ripartono
  StreamSubscription<GyroscopeEvent>? _gyroSub;
  StreamSubscription<UserAccelerometerEvent>? _accelSub;
  AppLifecycleListener? _lifecycle; // app visibile / in background

  // --- Stato mostrato a schermo ---
  FrameReport? report; // esito dell'ultimo frame
  String perfText = '';
  String? modelError;

  // --- Riepilogo periodico e temperatura ---
  LogSummary _summary = LogSummary();
  final Stopwatch _uptime = Stopwatch()..start(); // tempo dall'avvio
  final Stopwatch _summaryWindow = Stopwatch()..start();
  Timer? _summaryTimer; // callback periodica, come un timer ROS; va cancellata
  String thermalText = '';
  Map<dynamic, dynamic>? thermalInfo; // ultima lettura grezza (per decidere se il telefono scotta)

  // --- Allarme visivo ---
  bool alarmFlash = false; // bordo rosso acceso (lampeggia per qualche istante dopo un allarme)
  Timer? _alarmFlashTimer;

  // --- Controllo dei risultati (PC che non risponde, camera ferma) ---
  final ResultWatchdog _watchdog = ResultWatchdog(DateTime.now());
  Timer? _watchdogTimer;
  DateTime _lastWarningSound = DateTime(2000);
  final AudioPlayer _warnPlayer = AudioPlayer(); // separato: l'avviso non interrompe un allarme

  /// true mentre non arrivano risultati della rete: la schermata mostra l'avviso.
  bool get noResults => _watchdog.missing;

  /// true quando il collegamento è perso davvero (non un ritardo breve): suona l'avviso.
  bool get connectionLost => _watchdog.lost;

  /// Rete sul PC: tentativi di riconnessione falliti di fila (0 = il PC risponde). Letto dal plugin
  /// solo mentre mancano i risultati.
  int pcFailedAttempts = 0;
  bool _readingLink = false; // una lettura alla volta (il timer gira ogni 100 ms)

  /// Server della rete sul PC per questa sessione (null = rete sul telefono).
  String? get pcAddress => settings.usePc ? settings.pcAddress : null;

  /// Perché mancano i risultati, per il messaggio e il log.
  String get noResultsReason => settings.usePc ? 'il PC non risponde' : 'camera o rete ferme';

  // --- Misura del ritmo reale di analisi ---
  final RateMeter _rate = RateMeter();

  /// Analisi al secondo (media mobile); 0 mentre non arrivano risultati.
  double get measuredHz => _rate.hz;

  // --- Frequenza variabile ---
  bool _activeMode = false; // modalità azione (analisi senza limite di frequenza)
  bool _zoneMasksOn = true; // il plugin invia anche le maschere di forbidden_area (calibrazione)
  DateTime _lastPlaySeen = DateTime(2000); // ultimo portatore o palla visti

  // --- Audio ---
  final AudioPlayer _player = AudioPlayer();
  int autoAlarms = 0; // allarmi decisi dalla logica
  int manualAlarms = 0; // pressioni del pulsante (per segnare i landing nei test)

  // --- Overlay (icona a forma di occhio) ---
  // Il nostro overlay (zona, portatore, piedi: cosa usa la logica) si vede sempre.
  // true = in più box, confidenze e maschere grezzi disegnati dal plugin (cosa vede la rete).
  // La differenza di velocità è trascurabile: ~1-2 ms per frame (speed_3).
  bool showRaw = false;

  // --- Disegno a mano della zona ---
  BrushTool tool = BrushTool.trace;
  int brushSize = 1; // indice in kBrushSizesPx (0 piccolo, 1 medio, 2 grande)
  List<Offset> stroke = []; // bordo in corso (Traccia), coordinate di griglia
  Offset? lastBrush; // ultimo punto del pennello (Aggiungi/Cancella), coordinate di griglia

  bool _disposed = false; // dopo dispose() non si avvisa più nessuno (la schermata è chiusa)

  /// [logic]: solo per i test, una logica già preparata (es. con la zona proposta).
  DetectionController({required this.settings, this.useSensors = true, LandingLogic? logic})
    : logic = logic ?? LandingLogic() {
    debugPrint('*** INIZIO SESSIONE: ${settings.describe()} ***');
    // Tiene lo schermo acceso: senza, Android lo spegne, l'app va in pausa e la camera si chiude.
    WakelockPlus.enable();
    // Il controller ricorda l'impostazione anche se la vista nativa non è ancora pronta.
    yolo.setShowOverlays(showRaw);

    _startSensors();
    _startSummary();
    _startWatchdog();

    // Ci avvisa quando l'app esce dallo schermo e quando ci torna. onHide/onShow = app davvero non
    // visibile (Home, altra app, blocco schermo). La tendina delle notifiche o una finestra di
    // permesso la rendono solo "inattiva": non contano. Va rilasciato in dispose().
    _lifecycle = AppLifecycleListener(onHide: _onHide, onShow: _onShow);
  }

  /// Come setState: avvisa la schermata che qualcosa è cambiato, se è ancora aperta.
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Aggiorna lo stato e avvisa la schermata, come setState(() {...}) in un widget.
  void _update(void Function() change) {
    change();
    _notify();
  }

  // ------------------------------------------------------------------------------------------
  // Ciclo di vita: background, sensori, riepilogo
  // ------------------------------------------------------------------------------------------

  /// App non più visibile: la camera la ferma già il plugin, qui si fermano sensori e riepilogo.
  void _onHide() {
    debugPrint('*** APP IN BACKGROUND: sensori fermi ***');
    _stopSensors();
    _stopSummary();
    _stopWatchdog();
  }

  /// App di nuovo visibile. In background Android può non consegnare i dati dei sensori, quindi non
  /// si sa se il telefono è stato spostato: la zona si ricalibra SEMPRE (con conferma).
  void _onShow() {
    if (logic.zoneState == ZoneState.gaveUp) {
      debugPrint('*** RITORNO DAL BACKGROUND: analisi ancora ferma ***');
      return; // resta ferma finché l'utente non preme "Riprova"
    }
    debugPrint('*** RITORNO DAL BACKGROUND: ricalibrazione ***');
    _startSensors();
    _startSummary();
    _startWatchdog();
    _update(() => logic.startCalibration());
    _syncStreamingConfig();
  }

  void _startSummary() {
    _summary = LogSummary(); // scarta i dati di prima della pausa
    _summaryWindow.reset();
    _summaryTimer ??= Timer.periodic(kSummaryPeriod, (_) => _printSummary());
  }

  void _stopSummary() {
    _summaryTimer?.cancel();
    _summaryTimer = null;
  }

  /// Una riga che riassume gli ultimi kSummaryPeriod. La temperatura si chiede al codice nativo:
  /// "await" aspetta la risposta senza bloccare l'app (nel frattempo gira il resto).
  Future<void> _printSummary() async {
    final text = _summary.flush(window: _summaryWindow.elapsed, uptime: _uptime.elapsed);
    _summaryWindow.reset();
    final info = await yolo.getThermalInfo();
    final thermal = describeThermal(info);
    debugPrint('RIEPILOGO $text | zona ${logic.zoneState.name} | $thermal');
    // Rete sul PC: una riga con le medie del collegamento (JPEG, banda, andata-ritorno, tempi del PC).
    if (settings.usePc) debugPrint('COLLEGAMENTO ${describeRemote(await yolo.getRemoteStats())}');
    if (!_disposed) {
      _update(() {
        thermalText = thermal;
        thermalInfo = info;
      });
    }
  }

  /// Il controllo dei risultati riparte da zero (con l'attesa iniziale: camera e collegamento al PC
  /// hanno bisogno di qualche secondo) e guarda ogni 100 ms se i risultati arrivano.
  void _startWatchdog() {
    _watchdog.restart(DateTime.now());
    pcFailedAttempts = 0;
    _watchdogTimer ??= Timer.periodic(const Duration(milliseconds: 100), (_) => _checkResults());
  }

  /// Fermo voluto (background, analisi ferma): niente controllo e niente avviso in corso.
  void _stopWatchdog() {
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _watchdog.restart(DateTime.now());
    pcFailedAttempts = 0;
    _rate.reset(); // non si analizza: ritmo 0
    _notify();
  }

  /// Chiamata dal timer. Due livelli: quando i risultati smettono di arrivare, bordo e messaggio
  /// (subito); quando il collegamento è perso davvero (tentativi di riconnessione falliti, o troppo
  /// tempo), anche il suono, ripetuto finché manca. La fine la decide onResult (arriva un risultato).
  void _checkResults() {
    if (_disposed) return;
    final now = DateTime.now();
    final s = (_watchdog.silence(now).inMilliseconds / 1000).toStringAsFixed(1);
    if (_watchdog.check(now, active: _activeMode)) {
      debugPrint('*** NESSUN RISULTATO da $s s ($noResultsReason): RILEVAMENTO FERMO ***');
      _rate.reset(); // la pillola mostra 0/s, non l'ultimo ritmo prima del buco
      _notify();
    }
    if (!_watchdog.missing) return;
    if (settings.usePc) unawaited(_readRemoteLink());
    if (_watchdog.checkLost(now, pc: settings.usePc, failedAttempts: pcFailedAttempts)) {
      final why = settings.usePc && pcFailedAttempts >= kPcFailedAttemptsForSound
          ? '$pcFailedAttempts tentativi di riconnessione falliti'
          : 'nessun risultato da $s s';
      debugPrint('*** COLLEGAMENTO PERSO ($why): SUONO DI AVVISO ***');
      _lastWarningSound = now;
      unawaited(_playWarning());
      _notify();
    } else if (_watchdog.lost && now.difference(_lastWarningSound) >= kNoResultSoundRepeat) {
      _lastWarningSound = now;
      unawaited(_playWarning());
    }
  }

  /// Legge dal plugin i tentativi di riconnessione falliti (rete sul PC). Asincrona: il valore
  /// nuovo vale dal giro successivo del timer (100 ms dopo).
  Future<void> _readRemoteLink() async {
    if (_readingLink) return;
    _readingLink = true;
    try {
      final link = await yolo.getRemoteLink();
      final n = (link?['failedAttempts'] as num?)?.toInt() ?? 0;
      if (!_disposed && n != pcFailedAttempts) _update(() => pcFailedAttempts = n);
    } finally {
      _readingLink = false;
    }
  }

  /// Giroscopio e accelerometro a ~50 campioni/s. listen() registra la callback chiamata a ogni
  /// campione (come un subscriber ROS); l'iscrizione va cancellata quando non serve più.
  void _startSensors() {
    _motion = MotionMonitor(); // riparte pulito: niente movimenti rimasti in sospeso da prima
    if (useSensors && _gyroSub == null) {
      _gyroSub = gyroscopeEventStream(samplingPeriod: SensorInterval.gameInterval).listen(
        // e.timestamp = istante della misura (orologio di sistema), più preciso dell'arrivo
        // in Dart, dove i campioni possono arrivare a gruppi.
        (e) => _motion.addGyro(e.x, e.y, e.z, e.timestamp),
        onError: (Object e) => debugPrint('Giroscopio non disponibile: $e'),
      );
      // Accelerometro "lineare": accelerazione del telefono senza la gravità (m/s²).
      _accelSub = userAccelerometerEventStream(samplingPeriod: SensorInterval.gameInterval).listen(
        (e) => _motion.addAccel(e.x, e.y, e.z, e.timestamp),
        onError: (Object e) => debugPrint('Accelerometro non disponibile: $e'),
      );
    }
  }

  void _stopSensors() {
    _gyroSub?.cancel();
    _accelSub?.cancel();
    _gyroSub = null;
    _accelSub = null;
  }

  /// Zona mai trovata: si spegne tutto ciò che consuma (camera + rete, sensori, schermo acceso).
  /// pause() del plugin "stacca" la camera ma tiene il modello caricato: niente più frame.
  void _stopAnalysis() {
    debugPrint('*** ANALISI FERMATA: zona non trovata, camera spenta ***');
    yolo.pause();
    _stopSensors();
    _stopSummary();
    _stopWatchdog();
    WakelockPlus.disable(); // lo schermo può spegnersi da solo
  }

  /// Riaccende camera, sensori, riepilogo e schermo dopo "analisi ferma".
  void _wakeUp() {
    WakelockPlus.enable();
    _startSensors();
    _startSummary();
    _startWatchdog();
    yolo.resume();
  }

  // ------------------------------------------------------------------------------------------
  // Comandi dell'utente
  // ------------------------------------------------------------------------------------------

  /// Pulsante "Riprova": riaccende tutto e riparte con una calibrazione nuova.
  void resumeAnalysis() {
    debugPrint('*** RIPRESA ANALISI (utente) ***');
    _wakeUp();
    _update(() => logic.startCalibration());
    _syncStreamingConfig();
  }

  /// Pulsante "Ricalibra zona": da premere quando il telefono è stato spostato
  /// (o, nei test con le foto, quando si cambia foto).
  void recalibrate() {
    if (logic.zoneState == ZoneState.gaveUp) return resumeAnalysis(); // analisi ferma: riaccendi
    debugPrint('*** RICALIBRAZIONE ZONA (utente) ***');
    _update(() => logic.startCalibration());
    _syncStreamingConfig();
  }

  /// Pulsante "Conferma zona": la zona proposta diventa il riferimento fisso.
  void confirmZone() {
    _update(() => logic.confirmZone());
    debugPrint('*** ZONA CONFERMATA (utente): ${logic.zoneText} ***');
  }

  /// Occhio: mostra/nasconde i rilevamenti grezzi disegnati dal plugin.
  void toggleRaw() {
    _update(() => showRaw = !showRaw);
    debugPrint('*** OCCHIO ${showRaw ? 'ACCESO' : 'SPENTO'} ***'); // per confrontare i tempi nel log
    yolo.setShowOverlays(showRaw);
  }

  /// ⚙ → "Log completo": in Test si può passare al log completo (es. si è visto un bug) e tornare
  /// al ridotto; nel file resta la riga del cambio.
  void setFullLog(bool full) {
    if (LogConfig.full == full) return;
    LogConfig.full = full;
    debugPrint('*** LOG → ${full ? 'completo' : 'ridotto'} ***');
    // I tempi del plugin ("LandingTiming") seguono il livello del log.
    yolo.setStreamingConfig(streamingConfigFor(active: _activeMode, calibrating: _zoneMasksOn, pcAddress: pcAddress));
  }

  /// Pulsante: segna nel log che QUI c'è un landing (per confrontarlo con l'allarme automatico).
  void markLanding() {
    _update(() => manualAlarms++);
    unawaited(_playAlarm());
    debugPrint('*** ALLARME MANUALE (landing segnato dall\'utente) ***');
  }

  // ------------------------------------------------------------------------------------------
  // Disegno a mano della zona
  // ------------------------------------------------------------------------------------------

  /// Pulsanti "Disegna" / "Correggi" / "Disegna a mano": entra nel disegno a mano.
  /// [portrait] = schermo in verticale (serve a scegliere la griglia di riserva).
  void startDrawing({required bool portrait}) {
    if (logic.zoneState == ZoneState.gaveUp) _wakeUp(); // per disegnare serve vedere il campo
    // Griglia se non se ne conosce ancora una: frame 4:3, una cella ogni 4 pixel del frame
    // (160x120 in orizzontale, 120x160 in verticale con imgsz 640; 320x240 con la rete sul PC).
    final res = analysisResolutionFor(usePc: settings.usePc);
    final long = res.width ~/ 4, short = res.height ~/ 4;
    _update(() {
      logic.startEditing(fallbackW: portrait ? short : long, fallbackH: portrait ? long : short);
      tool = logic.displayZoneCells == 0 ? BrushTool.trace : BrushTool.add;
      stroke = [];
    });
    debugPrint('*** DISEGNO ZONA: inizio (${logic.displayZoneCells} celle di partenza) ***');
  }

  /// Conferma del disegno. false se la zona è vuota (la schermata mostra un messaggio).
  bool confirmDrawing() {
    if (!logic.confirmEditing()) return false;
    debugPrint('*** ZONA DISEGNATA A MANO CONFERMATA: ${logic.zoneText} ***');
    _notify();
    return true;
  }

  void cancelDrawing() {
    _update(() => logic.cancelEditing());
    _syncStreamingConfig();
    debugPrint('*** DISEGNO ZONA ANNULLATO: ${logic.zoneText} ***');
  }

  void selectTool(BrushTool t) => _update(() => tool = t);

  /// Dimensione del pennello: a ogni tocco piccolo → medio → grande → piccolo.
  void nextBrushSize() => _update(() => brushSize = (brushSize + 1) % kBrushSizesPx.length);

  // Gesti del dito sull'immagine durante il disegno. [map] converte lo schermo in griglia.
  void drawStart(Offset screen, GridMapping map) {
    final g = map.toGrid(screen);
    _update(() {
      if (tool == BrushTool.trace) {
        stroke = [g];
      } else {
        lastBrush = g;
        logic.brush(g, g, kBrushSizesPx[brushSize] / map.scale, add: tool == BrushTool.add);
      }
    });
  }

  void drawUpdate(Offset screen, GridMapping map) {
    final g = map.toGrid(screen);
    _update(() {
      if (tool == BrushTool.trace) {
        // Un punto ogni ~mezza cella basta e tiene il bordo leggero.
        if (stroke.isEmpty || (stroke.last - g).distance >= 0.5) stroke = [...stroke, g];
      } else {
        logic.brush(lastBrush ?? g, g, kBrushSizesPx[brushSize] / map.scale, add: tool == BrushTool.add);
        lastBrush = g;
      }
    });
  }

  /// Fine del gesto. false se il bordo tracciato non racchiude nessuna cella (la schermata
  /// mostra un messaggio).
  bool drawEnd() {
    var ok = true;
    if (tool == BrushTool.trace && stroke.isNotEmpty) {
      ok = logic.traceOutline(stroke);
    }
    _update(() {
      stroke = [];
      lastBrush = null;
    });
    return ok;
  }

  // ------------------------------------------------------------------------------------------
  // Callback del plugin
  // ------------------------------------------------------------------------------------------

  /// Chiamata da YOLOView ogni volta che la rete ha analizzato un frame.
  void onResult(List<YOLOResult> results) {
    if (_disposed) return; // schermata già chiusa: niente allarmi né comandi alla camera
    _rate.tick(DateTime.now());

    final now = DateTime.now();
    // Fine di un buco senza risultati. Se si stava calibrando, la calibrazione riparte da capo: il
    // buco non deve contare come tentativo fallito né consumare il tempo massimo.
    final wasLost = _watchdog.lost;
    final gap = _watchdog.resultArrived(now);
    if (gap != null) {
      final restart = logic.zoneState == ZoneState.calibrating;
      final attempts = pcFailedAttempts > 0 ? ', $pcFailedAttempts tentativi di riconnessione falliti' : '';
      debugPrint(
        '*** RISULTATI DI NUOVO dopo ${(gap.inMilliseconds / 1000).toStringAsFixed(1)} s senza'
        '${wasLost ? ' (collegamento perso$attempts)' : ' (solo ritardo, senza suono$attempts)'}'
        '${restart ? ' (calibrazione ripartita da capo)' : ''} ***',
      );
      pcFailedAttempts = 0;
      if (restart) logic.startCalibration();
    }
    final still = _motion.isStill(now);
    final peaks = _motion.takePeaks();
    final gyroAngle = _motion.windowAngleDeg;
    final movement = _motion.takeFinishedMovement(now);
    final moved = movement?.cameraMoved ?? false; // "?." e "??": se movement è null → false
    if (movement != null) {
      // Durante la calibrazione non c'è una zona da buttare: il movimento l'ha già fatta ripartire.
      final effect = logic.zoneState == ZoneState.calibrating
          ? '(calibrazione in corso)'
          : logic.zoneState == ZoneState.editing
          ? '(disegno in corso: si disegna su ciò che si vede ora)'
          : moved
          ? '→ ricalibrazione'
          : '(vibrazione, zona invariata)';
      debugPrint(
        '*** FINE MOVIMENTO: ruotata di ${movement.angleDeg.toStringAsFixed(1)}°, '
        'picco ${movement.peakGyro.toStringAsFixed(2)} rad/s, '
        '${movement.peakAccel.toStringAsFixed(1)} m/s² $effect ***',
      );
    }
    final stateBefore = logic.zoneState;
    final failedBefore = logic.failedAttempts;
    final r = logic.process(results, now: now, still: still, moved: moved);
    // L'allarme PRIMA di log e riepilogo: un errore lì non deve far perdere il suono (process()
    // ha già tolto l'armamento, quindi un allarme perso non tornerebbe fino al riarmo).
    if (r.alarm) {
      autoAlarms++;
      unawaited(_playAlarm());
      _flashAlarm();
    }
    if (logic.zoneState != stateBefore || logic.failedAttempts > failedBefore) {
      debugPrint('*** ${logic.zoneText} ***');
    }
    if (logic.zoneState == ZoneState.gaveUp && stateBefore != ZoneState.gaveUp) _stopAnalysis();

    _summary.addFrame(r, gyro: peaks.gyro, accel: peaks.accel);
    if (LogConfig.full) {
      _logFrame(results, r, peaks.gyro, gyroAngle, peaks.accel);
    } else if (r.alarm) {
      debugPrint('*** ALLARME AUTOMATICO: ${r.describe()}');
    }

    // In calibrazione si analizza al massimo ritmo: più frame = mediana più affidabile.
    _updateFrequency(r.playInSight || logic.zoneState == ZoneState.calibrating);

    _update(() => report = r);
  }

  /// Log completo di un frame (solo con LogConfig.full).
  void _logFrame(List<YOLOResult> results, FrameReport report, double gyro, double angle, double accel) {
    debugPrint(
      'frame [${measuredHz.toStringAsFixed(1)}/s, gyro ${gyro.toStringAsFixed(2)} rad/s '
      '${angle.toStringAsFixed(1)}°/1s, acc ${accel.toStringAsFixed(1)} m/s²]: '
      '${results.isEmpty ? '(niente)' : results.map(_describe).join(' | ')}',
    );
    debugPrint('logica: ${report.describe()}');
  }

  /// Frequenza alta se c'è gioco in vista, cioè un portatore o la palla (o c'era fino a kActiveHold
  /// fa), bassa altrimenti.
  void _updateFrequency(bool playInSight) {
    final now = DateTime.now();
    if (playInSight) _lastPlaySeen = now;
    // Durante il disegno l'analisi non serve: ritmo di riposo (l'anteprima resta fluida).
    final wantActive = logic.zoneState != ZoneState.editing && now.difference(_lastPlaySeen) < kActiveHold;
    final wantZoneMasks = logic.zoneState == ZoneState.calibrating;
    if (wantActive != _activeMode || wantZoneMasks != _zoneMasksOn) {
      if (LogConfig.full && wantActive != _activeMode) {
        debugPrint('Frequenza di analisi → ${wantActive ? 'massima (azione)' : '$kIdleHz Hz (riposo)'}');
      }
      if (LogConfig.full && wantZoneMasks != _zoneMasksOn) {
        debugPrint('Maschere di forbidden_area → ${wantZoneMasks ? 'sì (calibrazione)' : 'no'}');
      }
      _activeMode = wantActive;
      _zoneMasksOn = wantZoneMasks;
      yolo.setStreamingConfig(streamingConfigFor(active: wantActive, calibrating: wantZoneMasks, pcAddress: pcAddress));
    }
  }

  /// Dopo un cambio di stato deciso dall'utente (Ricalibra, Riprova, Annulla disegno, ritorno
  /// dal background) avvisa subito il plugin, senza aspettare il prossimo frame: altrimenti il
  /// primo frame della calibrazione arriverebbe ancora senza le maschere della zona (e magari a
  /// 2 analisi/s).
  void _syncStreamingConfig() => _updateFrequency(logic.zoneState == ZoneState.calibrating);

  /// Descrizione testuale di un singolo rilevamento.
  String _describe(YOLOResult r) {
    final conf = r.confidence.toStringAsFixed(2);
    final mask = MaskGrid.of(r);
    if (mask == null) return '${r.className} $conf (senza maschera)';
    return '${r.className} $conf (${mask.count} px)';
  }

  void onPerformance(YOLOPerformanceMetrics m) {
    _summary.addTiming(m.inferenceMs, m.processingTimeMs);
    if (LogConfig.full) {
      debugPrint(
        'tempi: rete ${m.inferenceMs.toStringAsFixed(0)} ms, '
        'totale ${m.processingTimeMs.toStringAsFixed(0)} ms',
      );
    }
    if (_disposed) return;
    _update(() {
      perfText =
          'rete ${m.inferenceMs.toStringAsFixed(0)} ms, '
          'totale ${m.processingTimeMs.toStringAsFixed(0)} ms';
    });
  }

  void onModelError(Object error, String modelPath, YOLOTask? task) {
    debugPrint('Errore modello: $error');
    if (_disposed) return;
    _update(() => modelError = 'Modello non caricato ($modelPath):\n$error');
  }

  // ------------------------------------------------------------------------------------------
  // Allarme
  // ------------------------------------------------------------------------------------------

  /// Bordo rosso lampeggiante per ~1.5 s dopo un allarme (6 cambi ogni 250 ms).
  void _flashAlarm() {
    _alarmFlashTimer?.cancel();
    var ticks = 0;
    _update(() => alarmFlash = true);
    _alarmFlashTimer = Timer.periodic(const Duration(milliseconds: 250), (t) {
      ticks++;
      if (_disposed) return t.cancel();
      _update(() => alarmFlash = ticks < 6 && !alarmFlash);
      if (ticks >= 6) t.cancel();
    });
  }

  /// Il telefono si sta scaldando troppo: stato termico Android "moderato" o peggio, oppure
  /// margine vicino alla soglia della limitazione pesante.
  bool get phoneHot {
    final status = thermalInfo?['thermalStatus'];
    final headroom = thermalInfo?['thermalHeadroom'];
    return (status is int && status >= 2) || (headroom is num && headroom >= 0.9);
  }

  /// Suona l'allarme. È "async" e nessuno aspetta la fine (unawaited): un errore qui non
  /// arriverebbe a nessuno, quindi si cattura e si scrive nel log.
  Future<void> _playAlarm() async {
    try {
      await _player.stop();
      if (_disposed) return; // schermata chiusa durante l'attesa: il player non esiste più
      await _player.play(AssetSource('sounds/alarm.wav'));
    } catch (e) {
      debugPrint('*** ERRORE AUDIO: allarme non suonato: $e ***');
    }
    _notify(); // aggiorna i contatori a schermo
  }

  /// Suono di avviso "nessun risultato" (diverso dall'allarme del landing).
  Future<void> _playWarning() async {
    try {
      await _warnPlayer.stop();
      if (_disposed) return;
      await _warnPlayer.play(AssetSource('sounds/warning.wav'));
    } catch (e) {
      debugPrint('*** ERRORE AUDIO: avviso non suonato: $e ***');
    }
  }

  /// Rilascia timer, sensori, ascoltatore del ciclo di vita, schermo acceso e audio.
  /// Come un distruttore C++, ma va chiamato a mano (lo fa la schermata quando si chiude).
  @override
  void dispose() {
    _disposed = true;
    _alarmFlashTimer?.cancel();
    _watchdogTimer?.cancel();
    _lifecycle?.dispose();
    _stopSummary();
    _stopSensors();
    WakelockPlus.disable();
    _player.dispose();
    _warnPlayer.dispose();
    super.dispose();
  }
}
