// Pulsanti e riquadri semitrasparenti usati sopra l'immagine della camera.

import 'package:material_ui/material_ui.dart';

/// Pulsante rotondo semitrasparente con un'icona. [big] = scelta importante (conferma zona…).
/// Il significato sta nel [tooltip] (tenendo premuto il pulsante).
class RoundButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final Color? color;
  final bool big;

  const RoundButton(this.icon, this.tooltip, this.onPressed, {super.key, this.color, this.big = false});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(6),
    child: IconButton.filled(
      tooltip: tooltip,
      onPressed: onPressed,
      iconSize: big ? 40 : 28,
      icon: Icon(icon),
      style: IconButton.styleFrom(backgroundColor: color ?? Colors.black54, foregroundColor: Colors.white),
    ),
  );
}

/// Riquadro scuro con un testo bianco (messaggio al centro, contatori). [small] = testo piccolo.
class MessageBox extends StatelessWidget {
  final String text;
  final bool small;
  final Color color; // sfondo: nero semitrasparente, arancione per gli avvisi

  const MessageBox(this.text, {super.key, this.small = false, this.color = Colors.black54});

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(horizontal: small ? 10 : 16, vertical: small ? 4 : 10),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(12)),
    child: Text(
      text,
      style: TextStyle(color: Colors.white, fontSize: small ? 13 : 17),
    ),
  );
}
