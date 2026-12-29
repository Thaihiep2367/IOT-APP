import 'dart:math';
import 'package:flutter/material.dart';

/// Joystick tròn kéo 360° xuất cặp giá trị x, y trong [-1.0, 1.0]
class Joystick360 extends StatefulWidget {
  final double size;
  final void Function(double x, double y) onChanged;
  final VoidCallback onReleased;

  const Joystick360({
    super.key,
    this.size = 165,
    required this.onChanged,
    required this.onReleased,
  });

  @override
  State<Joystick360> createState() => _Joystick360State();
}

class _Joystick360State extends State<Joystick360> {
  Offset _knob = Offset.zero;

  void _update(Offset localPos) {
    final radius = widget.size / 2 - 26;
    final center = Offset(widget.size / 2, widget.size / 2);
    var delta = localPos - center;
    if (delta.distance > radius) {
      delta = Offset.fromDirection(delta.direction, radius);
    }
    setState(() => _knob = delta);
    widget.onChanged(delta.dx / radius, -delta.dy / radius);
  }

  void _reset() {
    setState(() => _knob = Offset.zero);
    widget.onReleased();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onPanStart: (d) => _update(d.localPosition),
      onPanUpdate: (d) => _update(d.localPosition),
      onPanEnd: (_) => _reset(),
      onPanCancel: _reset,
      child: Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: const Color(0xFF0F172A),
          border: Border.all(color: const Color(0xFF38BDF8), width: 2),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: widget.size * 0.55,
              height: widget.size * 0.55,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF334155)),
              ),
            ),
            Transform.translate(
              offset: _knob,
              child: Container(
                width: 52,
                height: 52,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xFF2563EB),
                  boxShadow: [BoxShadow(color: Colors.black54, blurRadius: 8)],
                ),
                child: const Icon(Icons.control_camera, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Màn hình Radar quét 180° (CustomPainter)
class RadarView extends StatelessWidget {
  final Map<int, double> points;
  final int sweepAngle;

  const RadarView({
    super.key,
    required this.points,
    required this.sweepAngle,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _RadarPainter(points: points, sweepAngle: sweepAngle),
      child: const SizedBox.expand(),
    );
  }
}

class _RadarPainter extends CustomPainter {
  final Map<int, double> points;
  final int sweepAngle;

  _RadarPainter({required this.points, required this.sweepAngle});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height - 10;
    final maxR = min(size.width / 2 - 8, size.height - 16);
    if (maxR <= 10) return;

    final gridPaint = Paint()
      ..color = const Color(0xFF065F46)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    for (final frac in [0.33, 0.66, 1.0]) {
      canvas.drawArc(
        Rect.fromCircle(center: Offset(cx, cy), radius: maxR * frac),
        pi,
        pi,
        false,
        gridPaint,
      );
    }

    // Tia quét hiện tại
    final rad = pi * (1.0 - (sweepAngle / 180.0));
    final sweepPaint = Paint()
      ..color = const Color(0xFF34D399)
      ..strokeWidth = 2.2;
    canvas.drawLine(
      Offset(cx, cy),
      Offset(cx + cos(rad) * maxR, cy - sin(rad) * maxR),
      sweepPaint,
    );

    // Chấm vật cản (< 150 cm)
    final dotPaint = Paint()..color = const Color(0xFFEF4444);
    points.forEach((ang, cm) {
      if (cm > 2 && cm < 150) {
        final r = (cm / 150.0) * maxR;
        final a = pi * (1.0 - (ang / 180.0));
        canvas.drawCircle(
          Offset(cx + cos(a) * r, cy - sin(a) * r),
          4.5,
          dotPaint,
        );
      }
    });
  }

  @override
  bool shouldRepaint(covariant _RadarPainter old) => true;
}
