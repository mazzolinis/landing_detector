// Logo dell'app disegnato nel codice (nessuna immagine da aggiungere agli asset).

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Quadrato arrotondato con il telaio del tchoukball (rete a griglia) e, davanti, la zona
/// proibita a semicerchio. [color] è il colore di sfondo (quello della modalità scelta).
class AppLogo extends StatelessWidget {
  final double size;
  final Color color;

  const AppLogo({super.key, this.size = 48, required this.color});

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 250),
    width: size,
    height: size,
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(size * 0.28)),
    // CustomPaint: un "canvas" su cui si disegna a mano (come un QPainter in Qt).
    child: CustomPaint(painter: _LogoPainter()),
  );
}

class _LogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final ink = Colors.black.withValues(alpha: 0.85);
    final line = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.06
      ..strokeCap = StrokeCap.round;

    // Zona proibita: semicerchio pieno appoggiato sul bordo inferiore, con la linea di base.
    final zone = Rect.fromCircle(center: Offset(s * 0.5, s * 0.84), radius: s * 0.34);
    canvas.drawArc(zone, math.pi, math.pi, true, Paint()..color = Colors.black.withValues(alpha: 0.22));
    canvas.drawArc(zone, math.pi, math.pi, true, line);

    // Telaio: quadrato con la rete (griglia 3x3) sopra la zona.
    final frame = Rect.fromCenter(center: Offset(s * 0.5, s * 0.36), width: s * 0.34, height: s * 0.34);
    canvas.drawRRect(RRect.fromRectAndRadius(frame, Radius.circular(s * 0.04)), line);
    final net = Paint()
      ..color = ink
      ..strokeWidth = s * 0.03;
    for (var i = 1; i < 3; i++) {
      final dx = frame.left + frame.width * i / 3;
      final dy = frame.top + frame.height * i / 3;
      canvas.drawLine(Offset(dx, frame.top), Offset(dx, frame.bottom), net);
      canvas.drawLine(Offset(frame.left, dy), Offset(frame.right, dy), net);
    }
  }

  @override
  bool shouldRepaint(_LogoPainter oldDelegate) => false; // il disegno non cambia mai
}
