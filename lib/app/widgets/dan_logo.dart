import 'package:material_ui/material_ui.dart';

/// Theme-aware vector rendering of the Dan sunrise mark.
class DanLogo extends StatelessWidget {
  /// Creates a Dan logo.
  const new({
    required this.color,
    required this.semanticLabel,
    this.size = 96,
    this.strokeWidthFactor = defaultStrokeWidthFactor,
    super.key,
  });

  /// Default stroke width ratio used by in-app brand lockups.
  static const defaultStrokeWidthFactor = 0.024;

  /// Bold stroke width ratio matching the bundled app icon and native launch
  /// screen mark (`50 / 1024`).
  static const double iconStrokeWidthFactor = 50 / 1024;

  /// Circle radius expressed as a fraction of [size] (`315 / 1024`).
  static const double radiusFactor = 315 / 1024;

  /// Foreground color of the mark.
  final Color color;

  /// Accessible name announced for the mark.
  final String semanticLabel;

  /// Width and height of the square drawing area.
  final double size;

  /// Stroke width expressed as a fraction of [size].
  final double strokeWidthFactor;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      image: true,
      label: semanticLabel,
      child: CustomPaint(
        size: Size.square(size),
        painter: _DanLogoPainter(
          color: color,
          strokeWidthFactor: strokeWidthFactor,
        ),
      ),
    );
  }
}

class _DanLogoPainter extends CustomPainter {
  const new({required this.color, required this.strokeWidthFactor});

  static const double _horizonYFactor = 629.210 / 1024;

  final Color color;
  final double strokeWidthFactor;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = side * DanLogo.radiusFactor;
    final strokeWidth = side * strokeWidthFactor;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    canvas
      ..drawCircle(center, radius, paint)
      ..save()
      ..clipPath(
        Path()..addOval(Rect.fromCircle(center: center, radius: radius)),
      )
      ..drawLine(
        Offset(0, side * _horizonYFactor),
        Offset(size.width, side * _horizonYFactor),
        paint,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_DanLogoPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.strokeWidthFactor != strokeWidthFactor;
}
