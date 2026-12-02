// Schermata iniziale: scelte della sessione (modalità, log, qualità clip, orientamento) e "Avvia".

import 'dart:async'; // unawaited

import 'package:flutter/services.dart'; // SystemChrome: orientamento dello schermo
import 'package:material_ui/material_ui.dart';

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/logging/log_config.dart';
import 'package:landing_detector/logging/log_file.dart';
import 'package:landing_detector/settings/app_settings.dart';
import 'package:landing_detector/ui/detection/detection_page.dart';

/// Si apre a ogni avvio con le ultime scelte già impostate: un tocco su "Avvia" e si parte.
class StartPage extends StatefulWidget {
  final bool useSensors;

  const StartPage({super.key, this.useSensors = true});

  @override
  State<StartPage> createState() => _StartPageState();
}

class _StartPageState extends State<StartPage> {
  AppSettings? _settings; // null finché non sono state lette dal telefono
  bool _starting = false; // "Avvia" già premuto: un secondo tocco non apre una seconda camera

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([]); // la schermata iniziale gira liberamente
    // "then": quando la lettura (asincrona) finisce, si aggiorna la schermata.
    // Se la lettura fallisce (archivio rovinato) si parte dalle scelte predefinite invece di
    // restare per sempre sulla rotellina di caricamento.
    AppSettings.load()
        .catchError((Object e) {
          debugPrint('Impostazioni non lette, uso quelle predefinite: $e');
          return const AppSettings();
        })
        .then((s) {
          if (mounted) setState(() => _settings = s);
        });
  }

  /// Applica una modifica alle impostazioni ATTUALI (non a una copia vecchia: due tocchi
  /// ravvicinati, prima che lo schermo si ridisegni, non si annullano a vicenda).
  void _change(AppSettings Function(AppSettings) update) => setState(() => _settings = update(_settings!));

  /// "Avvia": salva le scelte, apre il log (in Test), blocca l'orientamento e apre la camera.
  /// Navigator è una pila di schermate: push ne mette una sopra, il "indietro" la toglie.
  /// "await" su push aspetta che la schermata della camera venga chiusa.
  Future<void> _start() async {
    if (_starting) return;
    _starting = true;
    try {
      await _runSession(_settings!);
    } finally {
      _starting = false; // "finally" gira anche se c'è un'eccezione, come un distruttore RAII
    }
  }

  Future<void> _runSession(AppSettings s) async {
    try {
      await s.save();
    } catch (e) {
      debugPrint('Impostazioni non salvate: $e'); // non grave: la sessione parte lo stesso
    }
    LogConfig.full = s.isTest && s.fullLog;
    if (s.isTest) await LogFile.open(s);
    // Senza "await": l'orientamento si applica da solo, non serve aspettare la risposta di Android.
    // "unawaited" dice esplicitamente che non aspettiamo questo Future (una promessa di risultato).
    unawaited(SystemChrome.setPreferredOrientations(s.deviceOrientations));
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DetectionPage(settings: s, useSensors: widget.useSensors),
      ),
    );
    // Ritorno alla schermata iniziale: fine della sessione.
    debugPrint('*** FINE SESSIONE ***');
    await LogFile.close();
    unawaited(SystemChrome.setPreferredOrientations([]));
  }

  @override
  Widget build(BuildContext context) {
    final s = _settings;
    if (s == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final theme = Theme.of(context);

    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Tchoukball Landing', style: theme.textTheme.headlineMedium),
        Text('modello ${modelNameFor(s.orientation)}', style: theme.textTheme.bodySmall),
      ],
    );
    final startButton = FilledButton.icon(
      onPressed: _start,
      icon: const Icon(Icons.play_arrow, size: 32),
      label: const Text('AVVIA', style: TextStyle(fontSize: 22)),
      style: FilledButton.styleFrom(minimumSize: const Size(220, 64)),
    );

    // Le opzioni: una riga per scelta (vedi _OptionRow in fondo al file).
    final options = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _OptionRow(
          'Modalità',
          s.isTest ? 'Raccoglie dati: log su file, contatori, pulsante "segna landing"' : 'Schermo pulito, nessun log',
          s.mode,
          const [(AppMode.match, 'Partita'), (AppMode.test, 'Test')],
          (v) => _change((cur) => cur.copyWith(mode: v)),
        ),
        if (s.isTest)
          _OptionRow(
            'Log',
            s.fullLog ? 'Una riga per ogni frame (file grandi)' : 'Un riepilogo ogni 10 s più gli eventi',
            s.fullLog,
            const [(false, 'Ridotto'), (true, 'Completo')],
            (v) => _change((cur) => cur.copyWith(fullLog: v)),
          ),
        _OptionRow(
          'Qualità clip',
          'Le clip arriveranno con un prossimo passo',
          s.clipQuality,
          const [(ClipQuality.low, 'Bassa'), (ClipQuality.high, 'Alta')],
          (v) => _change((cur) => cur.copyWith(clipQuality: v)),
          disabled: const {ClipQuality.high},
        ),
        _OptionRow('Orientamento', 'Bloccato per tutta la sessione, tranne "Automatico"', s.orientation, const [
          (OrientationChoice.landscape, 'Orizzontale'),
          (OrientationChoice.portrait, 'Verticale'),
          (OrientationChoice.auto, 'Automatico'),
        ], (v) => _change((cur) => cur.copyWith(orientation: v))),
      ],
    );

    // Stessi pezzi, disposti in base all'orientamento: in orizzontale opzioni a sinistra, titolo e
    // "Avvia" a destra; in verticale tutto in colonna. SingleChildScrollView: se lo schermo è
    // piccolo si scorre invece di tagliare il contenuto.
    return Scaffold(
      body: SafeArea(
        child: OrientationBuilder(
          builder: (context, orientation) => orientation == Orientation.landscape
              ? Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: options),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [title, startButton],
                        ),
                      ),
                    ),
                  ],
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      title,
                      const SizedBox(height: 24),
                      options,
                      const SizedBox(height: 32),
                      Center(child: startButton),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

/// Una scelta della schermata iniziale: titolo, pulsanti affiancati (SegmentedButton, uno
/// selezionato) e una riga di aiuto. `T` è il tipo del valore scelto (come un template C++):
/// AppMode, bool, ClipQuality, OrientationChoice.
class _OptionRow<T> extends StatelessWidget {
  final String label;
  final String? help;
  final T value;
  final List<(T, String)> choices; // (valore, testo del pulsante)
  final void Function(T) onChanged;
  final Set<T> disabled; // scelte visibili ma non selezionabili

  const _OptionRow(this.label, this.help, this.value, this.choices, this.onChanged, {this.disabled = const {}});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          SegmentedButton<T>(
            segments: [
              for (final (v, text) in choices)
                ButtonSegment(value: v, label: Text(text), enabled: !disabled.contains(v)),
            ],
            selected: {value},
            onSelectionChanged: (sel) => onChanged(sel.first),
            showSelectedIcon: false,
          ),
          if (help != null) Text(help!, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}
