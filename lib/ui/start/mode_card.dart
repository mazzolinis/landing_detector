// Scheda grande per scegliere la modalità (Partita / Test) nella schermata iniziale.

import 'package:material_ui/material_ui.dart';

/// Scheda toccabile con icona, titolo e descrizione. Quella scelta ha il bordo e lo sfondo del
/// suo [color]; il cambio è animato (AnimatedContainer interpola da solo i colori in 200 ms).
class ModeCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  const ModeCard({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final radius = BorderRadius.circular(16);
    // Semantics: dice ai lettori di schermo che è una scelta selezionabile.
    return Semantics(
      selected: selected,
      button: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.16) : scheme.surfaceContainer,
          borderRadius: radius,
          border: Border.all(color: selected ? color : scheme.outlineVariant, width: 2),
        ),
        // Material + InkWell: l'"onda" al tocco, tagliata sugli angoli arrotondati.
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(icon, color: selected ? color : scheme.onSurfaceVariant, size: 28),
                      const Spacer(),
                      if (selected) Icon(Icons.check_circle, color: color, size: 22),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    title,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    description,
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    maxLines: 2,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
