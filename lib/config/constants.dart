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

/// Rete sul PC (pipeline P): il PC si sceglie dopo "Avvia" (schermata di ricerca). Il server
/// (landing_detector/server/landing_server.py) si annuncia ogni secondo in broadcast UDP su
/// [kDiscoveryPort]; il telefono lo mostra finché lo sente, e lo dimentica dopo [kPcForgetAfter].
const int kDiscoveryPort = 5006;
const Duration kPcForgetAfter = Duration(milliseconds: 3500); // ~3 annunci persi
const int kDefaultPcPort = 5005; // porta TCP del server, se l'indirizzo a mano non la dice

/// Indirizzo proposto per l'inserimento a mano la prima volta (poi si propone l'ultimo usato).
/// Facoltativo, alla compilazione: --dart-define=PC_ADDRESS=127.0.0.1:5005 (cavo USB con adb reverse).
const String kPcAddressHint = String.fromEnvironment('PC_ADDRESS', defaultValue: '127.0.0.1:5005');

/// Frame mandati al PC: 1280x960 (4:3), per la rete s a 1280 → griglia delle maschere 320x240.
const Size kRemoteAnalysisResolution = Size(1280, 960);

/// Risoluzione dei frame analizzati in una sessione con la rete sul telefono o sul PC.
Size analysisResolutionFor({required bool usePc}) => usePc ? kRemoteAnalysisResolution : kAnalysisResolution;

/// Frequenza di analisi variabile (inferenze al secondo):
/// - "riposo": né portatore né palla in vista → si analizza poco, il telefono si scalda meno;
/// - "azione": c'è un portatore o la palla (es. durante un passaggio) → si analizza il più spesso possibile, cioè SENZA limite
///   (inferenceFrequency = null).
///   Attenzione: il plugin conta l'intervallo 1/frequenza dalla FINE dell'analisi precedente,
///   non dall'inizio. Con 30 Hz aspettava 33 ms dopo ogni analisi e poi un frame nuovo della
///   camera (che ne produce uno ogni 33 ms): ~50 ms persi a ogni frame, ~8 analisi/s invece di
///   ~14. Per questo in azione il limite si toglie del tutto.
const int kIdleHz = 2;

/// Quanto restare in modalità "azione" dopo l'ultimo portatore o l'ultima palla visti.
const Duration kActiveHold = Duration(seconds: 2);

/// Confidenza minima della palla per la modalità "azione" (non c'entra con il fallo). Bassa come
/// per i portatori: un falso positivo costa solo un po' di calore, una palla persa può costare un
/// passaggio. Da alzare se una falsa palla fissa tiene il telefono sempre in azione.
const double kBallMinConf = 0.25;

/// Controllo dei risultati (ResultWatchdog): se per troppo tempo non arriva nessun risultato della
/// rete (PC scollegato o che non risponde, camera ferma) si avvisa con un messaggio, un bordo
/// arancione e un suono diverso da quello del landing: in partita il silenzio vorrebbe dire
/// "nessun allarme" senza che nessuno se ne accorga.
/// - in azione si analizzano ~25 frame/s: 0.5 s = ~12 frame persi (non 4–5: col Wi-Fi ci sono già
///   buchi normali di 100–180 ms, e i risultati arrivano a Dart a gruppi);
/// - a riposo (kIdleHz = 2/s) un risultato ogni ~0.5 s: 1.5 s = ~3 risultati persi;
/// - all'avvio la camera e il collegamento al PC hanno bisogno di qualche secondo.
const Duration kNoResultTimeoutActive = Duration(milliseconds: 500);
const Duration kNoResultTimeoutIdle = Duration(milliseconds: 1500);
const Duration kNoResultStartGrace = Duration(seconds: 5);

/// Suono dell'avviso. Bordo arancione e messaggio compaiono subito (dicono il vero: in quel tempo un
/// landing non verrebbe visto); il suono solo quando il collegamento è perso davvero, non per un
/// ritardo del Wi-Fi (il 21/12 col Wi-Fi di casa due buchi di 0.7–0.8 s l'hanno fatto suonare).
/// - rete sul PC: dopo kPcFailedAttemptsForSound tentativi di riconnessione falliti di fila. Il
///   telefono chiude la connessione dopo 1 s senza risposta, riprova subito e poi una volta al
///   secondo: ~2 s col server spento, ~4.5 s col Wi-Fi bloccato. In ogni caso dopo
///   kNoResultSoundAfterPc senza risultati (es. camera ferma: nessun tentativo da contare);
/// - rete sul telefono: dopo kNoResultSoundAfter senza risultati.
const int kPcFailedAttemptsForSound = 3;
const Duration kNoResultSoundAfterPc = Duration(seconds: 5);
const Duration kNoResultSoundAfter = Duration(seconds: 2);

/// Finché il collegamento resta perso, il suono di avviso si ripete ogni kNoResultSoundRepeat.
const Duration kNoResultSoundRepeat = Duration(seconds: 5);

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

/// Lato lungo del frame di RIFERIMENTO per le soglie espresse in pixel: 640, il frame analizzato
/// dalla rete del telefono. Una soglia in pixel vale per l'immagine riportata a 640 di lato lungo,
/// quindi indica la stessa porzione d'immagine con qualunque rete e griglia delle maschere:
///   n640 (telefono): griglia 160x120 → 1 cella = 4x4 pixel di riferimento;
///   s1280 (PC):      griglia 320x240 → 1 cella = 2x2 pixel di riferimento.
/// Così una sola taratura vale per le due modalità (pipeline P, passo 5).
const double kRefFrameLongSide = 640;

/// Perché il frame conti come landing, i piedi nella zona devono coprire ALMENO kFeetMinAreaPx
/// pixel² del frame di riferimento (contro il rumore delle maschere) E almeno kFeetMinFraction
/// del totale dei piedi. 48 px² = 3 celle 4x4 della griglia del telefono (la vecchia soglia
/// kFeetMinCells = 3); sulla griglia 320x240 del PC diventano 12 celle. In celle: feetMinCells().
/// La frazione è disattivata (0): a 0.3 scartava landing veri (piedi al 27–37%) e non distingueva
/// i falsi (12–39%). Se un giocatore vicino, fermo appena DAVANTI alla zona, risultasse landing per
/// le caviglie, conviene abbassare kFeetFraction (fascia dei piedi più sottile).
const double kFeetMinAreaPx = 48;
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
