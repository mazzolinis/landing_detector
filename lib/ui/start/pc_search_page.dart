// Schermata di ricerca del PC (rete sul PC): si apre dopo "Avvia" se la rete scelta è "PC".
// Mostra i PC che si annunciano sulla rete (aggiornati dal vivo) e un indirizzo da scrivere a mano
// (cavo USB con adb reverse, o rete che blocca i broadcast). "Collega" chiude la schermata e
// restituisce l'indirizzo scelto ("host:porta"); il tasto indietro restituisce null.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:landing_detector/remote/pc_discovery.dart';

/// Chiave del pulsante Collega e del campo dell'indirizzo, per i test.
const kConnectButtonKey = Key('connect-button');
const kManualAddressKey = Key('manual-address');

/// Dopo quanto tempo senza PC trovati si mostra l'aiuto.
const Duration kSearchHintAfter = Duration(seconds: 5);

const String _manual = 'manual'; // scelta "indirizzo a mano" (gli altri valori sono indirizzi dei PC)

class PcSearchPage extends StatefulWidget {
  /// Ultimo PC usato ("host:porta", vuoto se nessuno): scelto di nuovo appena si fa sentire.
  final String lastAddress;

  /// Indirizzo proposto nel campo "a mano" se non c'è un ultimo PC.
  final String manualHint;

  final Color accent;

  /// Crea chi ascolta gli annunci; nei test un PcDiscovery senza socket.
  final PcDiscovery Function() createDiscovery;

  const PcSearchPage({
    super.key,
    required this.lastAddress,
    required this.manualHint,
    required this.accent,
    this.createDiscovery = PcDiscovery.new,
  });

  @override
  State<PcSearchPage> createState() => _PcSearchPageState();
}

class _PcSearchPageState extends State<PcSearchPage> {
  late final PcDiscovery _discovery;
  late final TextEditingController _manualText; // il testo del campo, letto e scritto da qui
  String? _selected; // indirizzo del PC scelto, _manual, o null (niente ancora)
  bool _userChose = false; // dopo un tocco dell'utente la scelta non cambia più da sola
  bool _showHint = false;
  Timer? _hintTimer;

  @override
  void initState() {
    super.initState();
    _manualText = TextEditingController(text: widget.lastAddress.isNotEmpty ? widget.lastAddress : widget.manualHint);
    // Un ultimo PC c'è: lo si propone già, scritto a mano; se poi si annuncia, si passa a lui.
    if (widget.lastAddress.isNotEmpty) _selected = _manual;
    _discovery = widget.createDiscovery()..addListener(_onFound);
    unawaited(_discovery.start());
    _hintTimer = Timer(kSearchHintAfter, () {
      if (mounted) setState(() => _showHint = true);
    });
  }

  /// L'elenco dei PC è cambiato. Finché l'utente non ha toccato nulla si sceglie da soli: l'ultimo
  /// PC usato se c'è, altrimenti il primo libero trovato (solo se non c'era già una scelta).
  void _onFound() {
    if (!mounted) return;
    setState(() {
      if (_userChose) return;
      final free = _discovery.pcs.where((pc) => !pc.busy).toList();
      final last = free.where((pc) => pc.address == widget.lastAddress);
      if (last.isNotEmpty) {
        _selected = last.first.address;
      } else if (_selected == null && free.isNotEmpty) {
        _selected = free.first.address;
      }
    });
  }

  void _choose(String value) => setState(() {
    // "A mano" serve per un indirizzo che non è nell'elenco (cavo, rete senza annunci): se il campo
    // contiene ancora un PC annunciato (l'ultimo usato), si propone l'indirizzo per il cavo.
    if (value == _manual && _discovery.pcs.any((pc) => pc.address == normalizePcAddress(_manualText.text))) {
      _manualText.text = widget.manualHint;
    }
    _selected = value;
    _userChose = true;
  });

  /// Indirizzo da usare, o null se la scelta non è valida (PC sparito, indirizzo scritto male).
  String? get _address {
    if (_selected == _manual) return normalizePcAddress(_manualText.text);
    final pc = _discovery.pcs.where((pc) => pc.address == _selected && !pc.busy);
    return pc.isEmpty ? null : pc.first.address;
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    _discovery.removeListener(_onFound);
    _discovery.dispose(); // chiude la porta e rilascia il lucchetto multicast
    _manualText.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pcs = _discovery.pcs;
    final address = _address;
    return Scaffold(
      appBar: AppBar(title: const Text('Rete sul PC')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                children: [
                  _SearchStatus(
                    found: pcs.length,
                    error: _discovery.error,
                    showHint: _showHint && pcs.isEmpty,
                    accent: widget.accent,
                  ),
                  for (final pc in pcs)
                    _ChoiceTile(
                      selected: _selected == pc.address,
                      enabled: !pc.busy,
                      icon: Icons.computer,
                      title: pc.name,
                      subtitle:
                          '${pc.address} · ${pc.model} · ${pc.precision}'
                          '${pc.busy ? ' · occupato da un altro telefono' : ''}',
                      accent: widget.accent,
                      onTap: () => _choose(pc.address),
                    ),
                  _ChoiceTile(
                    selected: _selected == _manual,
                    enabled: true,
                    icon: Icons.edit_outlined,
                    title: 'Indirizzo a mano',
                    subtitle: 'Cavo USB: adb reverse tcp:5005 tcp:5005, poi 127.0.0.1:5005',
                    accent: widget.accent,
                    onTap: () => _choose(_manual),
                  ),
                  if (_selected == _manual)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(56, 0, 8, 8),
                      child: TextField(
                        key: kManualAddressKey,
                        controller: _manualText,
                        keyboardType: TextInputType.url, // tastiera con punti e due punti
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: 'host:porta',
                          errorText: normalizePcAddress(_manualText.text) == null ? 'Indirizzo non valido' : null,
                        ),
                        // Toccare o scrivere nel campo è una scelta: un PC che si annuncia non lo chiude più.
                        onTap: () => _userChose = true,
                        // ricontrolla l'indirizzo e il pulsante
                        onChanged: (_) => setState(() => _userChose = true),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: SizedBox(
                width: double.infinity,
                height: 56,
                child: FilledButton.icon(
                  key: kConnectButtonKey,
                  // null = pulsante disattivato (grigio) finché non c'è un indirizzo valido
                  onPressed: address == null ? null : () => Navigator.of(context).pop(address),
                  icon: const Icon(Icons.link),
                  label: Text(
                    address == null ? 'SCEGLI UN PC' : 'COLLEGA',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: 1.1),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: widget.accent,
                    foregroundColor: Colors.black.withValues(alpha: 0.87),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                ),
              ),
            ),
            Text(
              'Il server sul PC si annuncia ogni secondo sulla rete locale.',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

/// Riga in alto: ricerca in corso, quanti PC trovati, aiuto se non se ne trova nessuno.
class _SearchStatus extends StatelessWidget {
  final int found;
  final String? error;
  final bool showHint;
  final Color accent;

  const _SearchStatus({required this.found, required this.error, required this.showHint, required this.accent});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = error ?? (found == 0 ? 'Cerco i PC sulla rete…' : 'PC trovati: $found (la ricerca continua)');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (error == null)
                SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: accent))
              else
                Icon(Icons.error_outline, color: theme.colorScheme.error),
              const SizedBox(width: 12),
              Expanded(child: Text(text, style: theme.textTheme.titleSmall)),
            ],
          ),
          if (showHint)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Nessun PC trovato. Il server è acceso? Telefono e PC sono sulla stessa rete '
                '(hotspot del telefono o stesso Wi-Fi)? Se la rete blocca la ricerca, scrivi '
                "l'indirizzo a mano.",
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }
}

/// Una possibilità dell'elenco: pallino pieno se scelta, grigia se non selezionabile.
class _ChoiceTile extends StatelessWidget {
  final bool selected;
  final bool enabled;
  final IconData icon;
  final String title;
  final String subtitle;
  final Color accent;
  final VoidCallback onTap;

  const _ChoiceTile({
    required this.selected,
    required this.enabled,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => ListTile(
    enabled: enabled,
    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
    leading: Icon(
      selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
      color: selected && enabled ? accent : null,
    ),
    title: Row(
      children: [
        Icon(icon, size: 18),
        const SizedBox(width: 8),
        Expanded(child: Text(title, overflow: TextOverflow.ellipsis)),
      ],
    ),
    subtitle: Text(subtitle),
    onTap: enabled ? onTap : null,
  );
}
