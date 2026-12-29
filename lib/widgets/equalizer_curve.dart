import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Dibujo de la curva del ecualizador.
class EqualizerCurve extends StatelessWidget {
  final List<double> gains;
  final double maxGain;
  final bool active;

  const EqualizerCurve({super.key, required this.gains, required this.maxGain, required this.active});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.infinite,
      painter: _CurvePainter(gains: gains, maxGain: maxGain, color: active ? AppColors.primary : Colors.white24),
    );
  }
}

class _CurvePainter extends CustomPainter {
  final List<double> gains;
  final double maxGain;
  final Color color;

  _CurvePainter({required this.gains, required this.maxGain, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final middle = size.height / 2;
    canvas.drawLine(Offset(0, middle), Offset(size.width, middle), Paint()..color = Colors.white10);
    if (gains.isEmpty || maxGain <= 0) return;

    double y(double gain) => middle - (gain / maxGain).clamp(-1.0, 1.0) * (middle - 3);
    // Cada punto al centro de su banda, y la línea llega hasta las orillas.
    final step = size.width / gains.length;
    final points = [
      Offset(0, y(gains.first)),
      for (int i = 0; i < gains.length; i++) Offset(step * (i + 0.5), y(gains[i])),
      Offset(size.width, y(gains.last)),
    ];

    final line = Path()..moveTo(points.first.dx, points.first.dy);
    for (int i = 1; i < points.length; i++) {
      final a = points[i - 1];
      final b = points[i];
      final x = (a.dx + b.dx) / 2;
      line.cubicTo(x, a.dy, x, b.dy, b.dx, b.dy);
    }

    final area = Path.from(line)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: color.a * 0.3), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_CurvePainter oldDelegate) => true;
}
