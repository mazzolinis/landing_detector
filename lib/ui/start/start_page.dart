// Schermata iniziale: scelte della sessione (modalità, rete, log, qualità clip, orientamento) e "Avvia".
// Con la rete sul PC, "Avvia" apre prima la ricerca del PC (pc_search_page.dart).

import 'dart:async'; // unawaited

import 'package:flutter/services.dart'; // SystemChrome: orientamento dello schermo
import 'package:material_ui/material_ui.dart';

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/logging/log_config.dart';
import 'package:landing_detector/logging/log_file.dart';
import 'package:landing_detector/remote/pc_discovery.dart';
import 'package:landing_detector/settings/app_settings.dart';
import 'package:landing_detector/ui/common/app_theme.dart';
import 'package:landing_detector/ui/detection/detection_page.dart';
import 'package:landing_detector/ui/start/app_logo.dart';
import 'package:landing_detector/ui/start/mode_card.dart';
import 'package:landing_detector/ui/start/option_row.dart';
import 'package:landing_detector/ui/start/pc_search_page.dart';

/// Chiave del pulsante Avvia, per trovarlo nei test (il testo cambia con la modalità).
const kStartButtonKey = Key('start-button');

/// Si apre a ogni avvio con le ultime scelte già impostate: un tocco su "Avvia" e si parte.
class StartPage extends StatefulWidget {
  final bool useSensors;

  /// Chi ascolta gli annunci dei PC (nei test un PcDiscovery senza socket).
  final PcDiscovery Function() createDiscovery;

  const StartPage({super.key, this.useSensors = true, this.createDiscovery = PcDiscovery.new});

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
    if (s.network == NetworkChoice.pc) {
      // Rete sul PC: prima si sceglie il PC. push<String> = la schermata restituisce una stringa
      // (l'indirizzo) quando si chiude; null se l'utente torna indietro.
      final address = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => PcSearchPage(
            lastAddress: s.pcAddress,
            manualHint: kPcAddressHint,
            accent: modeColor(s.mode),
            createDiscovery: widget.createDiscovery,
          ),
        ),
      );
      if (address == null || !mounted) return; // indietro: si resta nella schermata iniziale
      s = s.copyWith(pcAddress: address);
      setState(() => _settings = s); // la prossima volta si riparte da questo PC
    }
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
    final accent = modeColor(s.mode); // il colore della modalità scelta guida tutta la schermata

    final header = _Header(accent: accent);
    final modes = _ModeChoice(
      mode: s.mode,
      onChanged: (m) => _change((cur) => cur.copyWith(mode: m)),
    );
    final options = _OptionsCard(settings: s, accent: accent, change: _change);
    final startButton = _StartButton(isTest: s.isTest, accent: accent, onPressed: _start);
    final footer = Text(
      s.network == NetworkChoice.pc ? 'Rete sul PC: si sceglie dopo Avvia' : 'Modello ${modelNameFor(s.orientation)}',
      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.outline),
    );

    // Stessi pezzi, disposti in base all'orientamento. In tutti e due i casi AVVIA resta fermo in
    // basso (dove arriva il pollice) e solo le opzioni scorrono se lo schermo è piccolo.
    return Scaffold(
      body: SafeArea(
        child: OrientationBuilder(
          builder: (context, orientation) => orientation == Orientation.landscape
              // Orizzontale: a sinistra titolo, modalità e AVVIA; a destra le opzioni.
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 20, 12, 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [header, const SizedBox(height: 20), modes, const Spacer(), startButton],
                        ),
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(12, 20, 24, 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [options, const SizedBox(height: 10), footer],
                        ),
                      ),
                    ),
                  ],
                )
              // Verticale: tutto in colonna, AVVIA a tutta larghezza in fondo.
              : Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            header,
                            const SizedBox(height: 28),
                            modes,
                            const SizedBox(height: 20),
                            options,
                            const SizedBox(height: 10),
                            footer,
                          ],
                        ),
                      ),
                    ),
                    Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 20), child: startButton),
                  ],
                ),
        ),
      ),
    );
  }
}

/// Logo, nome dell'app e una riga che dice a cosa serve.
class _Header extends StatelessWidget {
  final Color accent;

  const _Header({required this.accent});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        AppLogo(color: accent),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Tchoukball Landing', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
              Text(
                'Allarme per i falli di atterraggio',
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Le due schede della modalità, affiancate e alte uguali (IntrinsicHeight misura la più alta).
class _ModeChoice extends StatelessWidget {
  final AppMode mode;
  final void Function(AppMode) onChanged;

  const _ModeChoice({required this.mode, required this.onChanged});

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ModeCard(
            icon: Icons.sports_handball,
            title: 'Partita',
            description: "Schermo pulito, solo l'allarme",
            color: modeColor(AppMode.match),
            selected: mode == AppMode.match,
            onTap: () => onChanged(AppMode.match),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: ModeCard(
            icon: Icons.science_outlined,
            title: 'Test',
            description: 'Log su file, contatori, "segna landing"',
            color: modeColor(AppMode.test),
            selected: mode == AppMode.test,
            onTap: () => onChanged(AppMode.test),
          ),
        ),
      ],
    ),
  );
}

/// Le scelte secondarie raccolte in un riquadro. AnimatedSize fa scorrere dolcemente il riquadro
/// quando la riga del log compare (Test) o sparisce (Partita), invece di farlo saltare.
class _OptionsCard extends StatelessWidget {
  final AppSettings settings;
  final Color accent;
  final void Function(AppSettings Function(AppSettings)) change;

  const _OptionsCard({required this.settings, required this.accent, required this.change});

  @override
  Widget build(BuildContext context) {
    final s = settings;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
      ),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 200),
        alignment: Alignment.topCenter,
        child: Column(
          children: [
            OptionRow<NetworkChoice>(
              icon: Icons.hub_outlined,
              label: 'Rete',
              help: switch (s.network) {
                NetworkChoice.phone => 'Rete sul telefono: funziona ovunque',
                NetworkChoice.pc => 'Rete più grande su un PC della stessa rete: lo scegli dopo Avvia',
              },
              value: s.network,
              choices: const [
                (value: NetworkChoice.phone, label: 'Telefono', icon: Icons.phone_android),
                (value: NetworkChoice.pc, label: 'PC', icon: Icons.computer),
              ],
              onChanged: (v) => change((cur) => cur.copyWith(network: v)),
              accent: accent,
            ),
            OptionRow<OrientationChoice>(
              icon: Icons.screen_rotation_alt,
              label: 'Orientamento',
              help: switch (s.orientation) {
                OrientationChoice.landscape => 'Orizzontale, bloccato per tutta la sessione',
                OrientationChoice.portrait => 'Verticale, bloccato per tutta la sessione',
                OrientationChoice.auto => 'Automatico: segue la rotazione del telefono',
              },
              value: s.orientation,
              choices: const [
                (value: OrientationChoice.landscape, label: 'Orizzontale', icon: Icons.stay_current_landscape),
                (value: OrientationChoice.portrait, label: 'Verticale', icon: Icons.stay_current_portrait),
                (value: OrientationChoice.auto, label: 'Automatico', icon: Icons.screen_rotation),
              ],
              onChanged: (v) => change((cur) => cur.copyWith(orientation: v)),
              accent: accent,
            ),
            if (s.isTest)
              OptionRow<bool>(
                icon: Icons.description_outlined,
                label: 'Log',
                help: s.fullLog ? 'Una riga per ogni frame (file grandi)' : 'Un riepilogo ogni 10 s più gli eventi',
                value: s.fullLog,
                choices: const [
                  (value: false, label: 'Ridotto', icon: null),
                  (value: true, label: 'Completo', icon: null),
                ],
                onChanged: (v) => change((cur) => cur.copyWith(fullLog: v)),
                accent: accent,
              ),
            OptionRow<ClipQuality>(
              icon: Icons.movie_outlined,
              label: 'Qualità clip',
              help: 'Le clip arriveranno con un prossimo passo',
              value: s.clipQuality,
              choices: const [
                (value: ClipQuality.low, label: 'Bassa', icon: null),
                (value: ClipQuality.high, label: 'Alta', icon: null),
              ],
              onChanged: (v) => change((cur) => cur.copyWith(clipQuality: v)),
              accent: accent,
              disabled: const {ClipQuality.high},
            ),
          ],
        ),
      ),
    );
  }
}

/// Il pulsante grande in basso, nel colore della modalità e con il suo nome.
class _StartButton extends StatelessWidget {
  final bool isTest;
  final Color accent;
  final VoidCallback onPressed;

  const _StartButton({required this.isTest, required this.accent, required this.onPressed});

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    height: 64,
    child: FilledButton.icon(
      key: kStartButtonKey,
      onPressed: onPressed,
      icon: const Icon(Icons.play_arrow_rounded, size: 34),
      label: Text(
        isTest ? 'AVVIA TEST' : 'AVVIA PARTITA',
        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: 1.2),
      ),
      style: FilledButton.styleFrom(
        backgroundColor: accent,
        foregroundColor: Colors.black.withValues(alpha: 0.87),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
    ),
  );
}
