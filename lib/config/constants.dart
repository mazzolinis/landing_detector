// Costanti dell'app: modello, camera, soglie e tempi da tarare.
// Tutti i numeri da regolare durante i test stanno qui, in un posto solo
// (come un file di parametri .yaml di ROS, ma compilato).

import 'dart:ui' show Size;

import 'package:landing_detector/settings/app_settings.dart';

// ============================================================================================
// Modello e camera
// ============================================================================================

/// Modello in uso: nome del file (senza .tflite) dentro `assets/models/`.
/// Per passare a un'altra versione (o tornare al backup) basta cambiare questa riga.
///
/// Convenzione per i nomi: `landing_<architettura><imgsz>_v<versione>`,
/// es. `landing_n640_v2` = YOLO26n-seg, imgsz 640, seconda versione del dataset/training.
/// (`landing_640` è il modello v1, YOLO26s-seg addestrato a 1280: nome vecchio, va bene così.)
///
/// ATTENZIONE: il plugin copia il modello dagli asset nella memoria dell'app solo la PRIMA
/// volta e poi riusa la copia finché il nome non cambia. Quindi un modello nuovo deve avere
/// SEMPRE un nome nuovo: non sovrascrivere mai un file esistente con un altro modello.
const String kModelName = 'landing_n640_v6';

/// imgsz con cui il modello in uso è stato esportato (il numero nel nome del file).
const int kModelSize = 640;

/// Percorso del modello dentro gli asset dell'app (cartella dichiarata in pubspec.yaml).
/// '$kModelName' inserisce il valore nella stringa (come std::format in C++).
const String kModelPath = 'assets/models/$kModelName.tflite';

/// Modelli con ingresso RETTANGOLARE, come il frame della camera (4:3): la rete non elabora più
/// il bordo nero del letterbox (un quarto dell'ingresso quadrato) → ~20–25% di calcolo in meno.
/// Stessi pesi del modello quadrato (stesso addestramento a 640), esportati con:
///   orizzontale (640 di larghezza × 480 di altezza): `yolo export ... imgsz=480,640`
///   verticale   (480 × 640):                          `yolo export ... imgsz=640,480`
/// Ognuno va bene solo nel suo orientamento, quindi si usano quando l'orientamento della sessione
/// è bloccato; con "automatico" resta il modello quadrato. Nome: `<nome>_<L>x<A>` invece di 640.
const String kModelNameLandscape = 'landing_n640x480_v6';
const String kModelNamePortrait = 'landing_n480x640_v6';

/// Modello da usare per un orientamento della sessione.
String modelNameFor(OrientationChoice orientation) => switch (orientation) {
  OrientationChoice.landscape => kModelNameLandscape,
  OrientationChoice.portrait => kModelNamePortrait,
  OrientationChoice.auto => kModelName,
};

/// Risoluzione dei frame passati alla rete: 4:3 come l'anteprima, lato lungo = imgsz.
const Size kAnalysisResolution = Size(kModelSize * 1.0, kModelSize * 0.75);

/// Frequenza di analisi variabile (inferenze al secondo):
/// - "riposo": nessun portatore di palla in vista → si analizza poco, il telefono si scalda meno;
/// - "azione": c'è un portatore → si analizza il più spesso possibile, cioè SENZA limite
///   (inferenceFrequency = null).
///   Attenzione: il plugin conta l'intervallo 1/frequenza dalla FINE dell'analisi precedente,
///   non dall'inizio. Con 30 Hz aspettava 33 ms dopo ogni analisi e poi un frame nuovo della
///   camera (che ne produce uno ogni 33 ms): ~50 ms persi a ogni frame, ~8 analisi/s invece di
///   ~14. Per questo in azione il limite si toglie del tutto.
const int kIdleHz = 2;

/// Quanto restare in modalità "azione" dopo l'ultimo portatore visto.
const Duration kActiveHold = Duration(seconds: 2);

// ============================================================================================
// Logica del fallo (da tarare durante i test)
// ============================================================================================

/// Confidenza minima per considerare un portatore (carrier_ground / carrier_jump).
/// Bassa perché il modello attuale vede il landing vero a ~0.3: da alzare dopo il riaddestramento.
const double kCarrierMinConf = 0.25;

/// Confidenza minima perché un rilevamento di forbidden_area entri nella calibrazione.
const double kZoneMinConf = 0.25;

/// Durata della calibrazione della zona (dal primo frame analizzato dopo l'avvio/ricalibrazione).
const Duration kCalibDuration = Duration(seconds: 3);

/// La calibrazione riesce solo se la rete vede la zona in almeno kCalibMinFrames frame E in
/// almeno kCalibMinSeenFraction dei frame analizzati. La frazione evita di proporre una zona
/// vista solo nei primi frame (es. camera coperta subito dopo). Altrimenti: nuovo tentativo.
const int kCalibMinFrames = 5;
const double kCalibMinSeenFraction = 0.5;

/// Dopo kMaxCalibAttempts calibrazioni di fila senza zona l'app smette di analizzare (camera
/// spenta) finché l'utente non preme "Riprova". kMaxCalibTime copre il caso in cui il telefono
/// non è mai fermo (es. in tasca mentre si cammina): lì la calibrazione resta "in attesa" e i
/// tentativi non verrebbero mai contati.
const int kMaxCalibAttempts = 5;
const Duration kMaxCalibTime = Duration(seconds: 30);

/// Raggi del pennello per disegnare la zona (piccolo, medio, grande), in pixel dello schermo.
/// Prima era uno solo, 22 px: troppo grande, si aggiungeva o cancellava sempre troppo.
const List<double> kBrushSizesPx = [6, 12, 20];
const List<String> kBrushSizeNames = ['piccolo', 'medio', 'grande'];

/// Telefono "fermo" = per almeno kStillTime nessun campione "in movimento". Un campione è in
/// movimento se:
///  - |ω| ≥ kStillGyroRate (movimenti rapidi, urti). 0.08 rad/s ≈ 4.6°/s: in zone_calib_3 il
///    telefono fermo in mano sta a 0.01–0.05 rad/s;
///  - oppure l'angolo di cui il telefono è ruotato nell'ultimo kStillTime supera kStillAngleDeg
///    (movimenti lenti: 0.03 rad/s non supera nessuna soglia di velocità ragionevole, ma in 1 s
///    fa 1.7°). Il tremolio della mano oscilla avanti e indietro e quasi si annulla.
const double kStillGyroRate = 0.08;
const double kStillAngleDeg = 1.0;
const Duration kStillTime = Duration(seconds: 1);

/// A fine movimento, la camera è considerata SPOSTATA (→ ricalibrazione) se:
///  - è ruotata di almeno kMovedAngleDeg rispetto all'inizio (1° ≈ 2–3 celle della griglia);
///  - oppure il movimento è stato FORTE: picco |ω| ≥ kStrongGyroRate o accelerazione lineare
///    ≥ kStrongAccel. Dopo uno scossone l'angolo integrato è poco affidabile, e il giroscopio
///    non vede le traslazioni (telefono spostato di lato senza ruotarlo): meglio ricalibrare.
///    In zone_calib_4: movimenti lenti in mano 0.1–0.6 rad/s, rotazioni 1.5–3, scossoni 4–8.
///    L'accelerometro è nuovo: 3 m/s² (~0.3 g) è una prima stima, da tarare col log ("acc").
/// Altrimenti è una vibrazione: il rilevamento riprende con la zona di prima.
const double kMovedAngleDeg = 1.0;
const double kStrongGyroRate = 1.0;
const double kStrongAccel = 3.0;

/// Frazione più bassa della maschera del portatore considerata "piedi" (0.15 = ultimo 15%
/// dell'altezza del giocatore).
const double kFeetFraction = 0.15;

/// Perché il frame conti come landing, le celle dei piedi nella zona devono essere ALMENO
/// kFeetMinCells (contro il rumore delle maschere) E almeno kFeetMinFraction del totale dei piedi.
/// La frazione è disattivata (0): a 0.3 scartava landing veri (piedi al 27–37%) e non distingueva
/// i falsi (12–39%). Se un giocatore vicino, fermo appena DAVANTI alla zona, risultasse landing per
/// le caviglie, conviene abbassare kFeetFraction (fascia dei piedi più sottile).
const int kFeetMinCells = 3;
const double kFeetMinFraction = 0;

/// Punteggio mobile: +1 per frame con landing, −1 senza (minimo 0, massimo kScoreMax).
/// L'allarme suona quando il punteggio RAGGIUNGE kScoreThreshold; poi si "riarma" solo
/// quando il punteggio torna a 0 (così un landing lungo non fa suonare a ripetizione).
const int kScoreThreshold = 3;

/// Tetto del punteggio: senza, un landing lungo accumulerebbe tanti punti e ci vorrebbe
/// molto tempo per tornare a 0 e riarmare l'allarme.
const int kScoreMax = 5;

// ============================================================================================
// Log e plugin
// ============================================================================================

/// Ogni quanto si scrive la riga RIEPILOGO (in entrambe le modalità).
const Duration kSummaryPeriod = Duration(seconds: 10);

/// Classi di cui il plugin costruisce e invia la maschera. Ogni maschera 160x120 costava ~20 ms
/// per frame; dopo le modifiche al plugin ~1–2 ms (speed_3), ma si chiedono comunque solo quelle
/// che servono: i portatori sempre, forbidden_area solo durante la calibrazione (a zona attiva la
/// zona è un riferimento fisso). ball non serve mai alla logica: arriva solo il box.
/// (maskClasses è un parametro aggiunto da noi al plugin, vedi packages/ultralytics_yolo.)
const List<String> kCarrierClasses = ['carrier_ground', 'carrier_jump'];
const List<String> kCalibMaskClasses = [...kCarrierClasses, 'forbidden_area']; // "..." = spread
