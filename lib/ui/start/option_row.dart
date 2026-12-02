// Una scelta secondaria della schermata iniziale (log, qualità clip, orientamento).

import 'package:material_ui/material_ui.dart';

/// Una possibilità della scelta: valore, testo, icona facoltativa.
typedef OptionChoice<T> = ({T value, String label, IconData? icon});

/// Titolo con icona, pulsanti affiancati a tutta larghezza (SegmentedButton, uno selezionato) e
/// una riga di aiuto sulla scelta attiva. `T` è il tipo del valore scelto (come un template C++):
/// bool, ClipQuality, OrientationChoice.
///
/// Se lo spazio è stretto e le scelte hanno un'icona, si mostra solo l'icona (il testo resta nel
/// tooltip e nella riga di aiuto): così tre pulsanti stanno anche su un telefono in verticale.
class OptionRow<T> extends StatelessWidget {
  final IconData icon;
  final String label;
  final String help;
  final T value;
  final List<OptionChoice<T>> choices;
  final void Function(T) onChanged;
  final Color accent; // colore della scelta attiva (quello della modalità)
  final Set<T> disabled; // scelte visibili ma non selezionabili

  const OptionRow({
    super.key,
    required this.icon,
    required this.label,
    required this.help,
    required this.value,
    required this.choices,
    required this.onChanged,
    required this.accent,
    this.disabled = const {},
  });

  /// Larghezza sotto la quale le scelte con icona perdono il testo.
  static const double _iconsOnlyBelow = 360;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: scheme.onSurfaceVariant),
              const SizedBox(width: 8),
              Text(label, style: theme.textTheme.titleSmall),
            ],
          ),
          const SizedBox(height: 6),
          // LayoutBuilder: fa sapere al widget quanto spazio ha a disposizione.
          LayoutBuilder(
            builder: (context, constraints) {
              final iconsOnly = constraints.maxWidth < _iconsOnlyBelow && choices.every((c) => c.icon != null);
              return SegmentedButton<T>(
                segments: [
                  for (final c in choices)
                    ButtonSegment(
                      value: c.value,
                      tooltip: c.label,
                      icon: c.icon == null ? null : Icon(c.icon),
                      label: iconsOnly ? null : Text(c.label),
                      enabled: !disabled.contains(c.value),
                    ),
                ],
                selected: {value},
                onSelectionChanged: (sel) => onChanged(sel.first),
                showSelectedIcon: false,
                expandedInsets: EdgeInsets.zero, // a tutta larghezza
                style: SegmentedButton.styleFrom(
                  selectedBackgroundColor: accent.withValues(alpha: 0.22),
                  selectedForegroundColor: accent,
                  side: BorderSide(color: scheme.outlineVariant),
                ),
              );
            },
          ),
          const SizedBox(height: 4),
          Text(help, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}
