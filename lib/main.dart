// Passo 4b.1: zona proibita fissa, calibrata con la rete e confermata dall'utente.
//
// Zona proibita (macchina a stati, vedi ZoneState):
//   calibrazione (3 s) → proposta → [utente: Conferma] → attiva
//        ↺ zona non trovata: nuovo tentativo automatico
//        ↘ dopo kMaxCalibAttempts tentativi (o kMaxCalibTime): ANALISI FERMA (camera spenta,
//          per non scaldare il telefono se l'app è partita per errore, es. in tasca) → [Riprova]
//   In qualsiasi momento: [Disegna] → disegno a mano (pennello) → [Conferma] → attiva.
//   Durante la calibrazione si raccolgono le maschere di forbidden_area e si prende la
//   mediana cella per cella. Una volta attiva, la zona è un riferimento FISSO: la rete non
//   la modifica più (così un errore della rete non si accumula sul riferimento).
//   Il giroscopio (MotionMonitor) dice se il telefono è fermo: la calibrazione raccoglie
//   frame solo a telefono fermo; a zona attiva il rilevamento va in pausa mentre si muove e,
//   se a fine movimento la camera risulta ruotata o il movimento è stato forte (velocità
//   angolare o accelerazione alte), si ricalibra. Una vibrazione lieve lascia la zona com'è.
//
// Pipeline per ogni frame analizzato:
//   1. il plugin "ultralytics_yolo" (YOLOView, codice nativo) esegue la rete sulla GPU e ci
//      passa i rilevamenti con le maschere tramite la callback onResult;
//   2. LandingLogic.process() (logica pura, senza grafica, testabile) aggiorna la calibrazione
//      oppure, a zona attiva, decide se il frame è un landing e aggiorna il punteggio mobile;
//   3. se il punteggio raggiunge la soglia, suona l'allarme;
//   4. LogicOverlayPainter disegna sopra la camera cosa "pensa" la logica: zona (gialla in
//      calibrazione/proposta, arancio se attiva), corpo del portatore e piedi (rossi se nella zona).
//
// Formato delle maschere:
//   result.mask è una matrice (lista di righe) che copre TUTTO il frame a 1/4 della
//   risoluzione del modello (frame 4:3, imgsz 640 → 160x120 in orizzontale, 120x160 in
//   verticale). Ogni cella contiene un "logit": > 0 significa "questo pixel appartiene
//   all'oggetto", 0 = fuori. Tutte le maschere di un frame usano la stessa griglia.
//
// Dove sta il codice (un file per argomento, vedi "Struttura del codice" in CLAUDE.md):
//   config/      costanti da tarare (constants.dart) e configurazione dello streaming del plugin
//   settings/    scelte della schermata iniziale (AppSettings) salvate sul telefono
//   logic/       Dart puro, provato con flutter test: LandingLogic, FrameReport, ZoneState,
//                ZoneCalibrator, MotionMonitor, disegno sulla griglia (zone_grid.dart)
//   logging/     livello del log, log su file, riepilogo periodico e stato termico
//   ui/start/    schermata iniziale
//   ui/detection/ schermata dal vivo: pagina (grafica), controller (stato e comportamento),
//                pillola di stato, comandi, pannello ⚙, overlay, conversione griglia ↔ schermo
//   ui/common/   tema e pulsanti rotondi condivisi
// Questo file contiene solo il punto di ingresso (main) e il widget radice dell'app.

import 'package:material_ui/material_ui.dart';

import 'package:landing_detector/ui/common/app_theme.dart';
import 'package:landing_detector/ui/start/start_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized(); // serve prima di usare i plugin
  runApp(const LandingApp());
}

/// Widget radice dell'app: imposta tema e schermata iniziale. Non ha stato.
class LandingApp extends StatelessWidget {
  /// false nei test: lì non esiste il giroscopio nativo.
  final bool useSensors;

  const LandingApp({super.key, this.useSensors = true});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Landing Detector',
      debugShowCheckedModeBanner: false, // niente striscia "DEBUG" nell'angolo
      // Tema scuro: si legge meglio sopra la camera e in palestra.
      theme: buildAppTheme(),
      home: StartPage(useSensors: useSensors),
    );
  }
}
