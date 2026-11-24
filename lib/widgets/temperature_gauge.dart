import 'dart:math' as math;

import 'package:flutter/material.dart';

class IoTTemperatureGauge extends StatelessWidget {
  /// Null when no valid reading is available (sensor fault / no data yet):
  /// the needle is hidden instead of pointing at a misleading value.
  final double? temperature;

  /// Null when unavailable; rendered as "--%".
  final double? humidity;
  final double size;
  final double minTemp;
  final double maxTemp;

  const IoTTemperatureGauge({
    super.key,
    required this.temperature,
    required this.humidity,
    this.size = 300.0,
    this.minTemp = -50.0,
    this.maxTemp = 100.0,
  });

  @override
  Widget build(BuildContext context) {
    final clampedTemp = (temperature ?? minTemp).clamp(minTemp, maxTemp);

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: minTemp, end: clampedTemp),
      duration: const Duration(milliseconds: 600),
      curve: Curves.easeOutCubic,
      builder: (context, animatedTemp, _) {
        return SizedBox(
          width: size,
          height: size,
          child: CustomPaint(
            painter: _IoTGaugePainter(
              temperature: animatedTemp,
              hasTemperature: temperature != null,
              humidity: humidity,
              minTemp: minTemp,
              maxTemp: maxTemp,
            ),
          ),
        );
      },
    );
  }
}

class _IoTGaugePainter extends CustomPainter {
  final double temperature;
  final bool hasTemperature;
  final double? humidity;
  final double minTemp;
  final double maxTemp;

  _IoTGaugePainter({
    required this.temperature,
    required this.hasTemperature,
    required this.humidity,
    required this.minTemp,
    required this.maxTemp,
  });

  // 270-degree sweep starting from bottom-left (135 deg) to bottom-right (405 deg)
  static const double _startAngle = 135 * math.pi / 180;
  static const double _sweepAngle = 270 * math.pi / 180;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    _drawBezelAndDial(canvas, center, radius);
    _drawGradientArc(canvas, center, radius);
    _drawTicksAndLabels(canvas, center, radius);
    _drawHumidityReadout(canvas, center, radius);
    if (hasTemperature) _drawNeedle(canvas, center, radius);
  }

  void _drawBezelAndDial(Canvas canvas, Offset center, double radius) {
    // Outer metallic-inspired dark bezel
    final outerBezelPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF3A3F47), Color(0xFF1C1F24), Color(0xFF2D3239)],
      ).createShader(Rect.fromCircle(center: center, radius: radius));

    canvas.drawCircle(center, radius, outerBezelPaint);

    // Subtle inner rim
    final innerRimPaint = Paint()
      ..color = const Color(0xFF4A5058)
      ..style = PaintingStyle.stroke
      ..strokeWidth = radius * 0.015;
    canvas.drawCircle(center, radius * 0.93, innerRimPaint);

    // Clean modern dark dial face
    final dialPaint = Paint()
      ..shader = const RadialGradient(
        colors: [Color(0xFF1D2025), Color(0xFF131518)],
      ).createShader(Rect.fromCircle(center: center, radius: radius * 0.92));

    canvas.drawCircle(center, radius * 0.92, dialPaint);
  }

  void _drawGradientArc(Canvas canvas, Offset center, double radius) {
    final arcRadius = radius * 0.56;
    final strokeWidth = radius * 0.11;
    final rect = Rect.fromCircle(center: center, radius: arcRadius);

    // Stops normalized to [-50, 100] (span = 150)
    // -50 -> 0.0 | 0 -> 0.333 | 19 -> 0.46 | 24 -> 0.493 | 29 -> 0.527 | 65 -> 0.767 | 100 -> 1.0
    final gradient = SweepGradient(
      startAngle: 0.0,
      endAngle: _sweepAngle,
      transform: const GradientRotation(_startAngle),
      colors: const [
        Color(0xFF0D47A1), // -50°C Deep Blue
        Color(0xFF0288D1), //   0°C Cool Blue
        Color(0xFF2E7D32), //  19°C Room Temp Lower (-5)
        Color(0xFF4CAF50), //  24°C Ideal Room Temp
        Color(0xFF2E7D32), //  29°C Room Temp Upper (+5)
        Color(0xFFFB8C00), //  65°C Hot Orange
        Color(0xFFC62828), // 100°C Extreme Red
      ],
      stops: const [0.0, 0.333, 0.460, 0.493, 0.527, 0.767, 1.0],
    );

    final arcPaint = Paint()
      ..shader = gradient.createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.butt;

    canvas.drawArc(rect, _startAngle, _sweepAngle, false, arcPaint);
  }

  void _drawTicksAndLabels(Canvas canvas, Offset center, double radius) {
    final totalRange = maxTemp - minTemp; // 150
    const int majorStep = 15; // 10 major intervals (-50 to 100)
    const int minorStep = 3; // 5 subdivisions per major interval

    final tickOuterRadius = radius * 0.71;
    final majorTickInner = radius * 0.63;
    final minorTickInner = radius * 0.67;
    final labelRadius = radius * 0.80;

    final majorTickPaint = Paint()
      ..color = const Color(0xFFE2E6EC)
      ..strokeWidth = radius * 0.012
      ..strokeCap = StrokeCap.round;

    final minorTickPaint = Paint()
      ..color = const Color(0xFF6C737F)
      ..strokeWidth = radius * 0.006
      ..strokeCap = StrokeCap.round;

    for (
      int temp = minTemp.toInt();
      temp <= maxTemp.toInt();
      temp += minorStep
    ) {
      final fraction = (temp - minTemp) / totalRange;
      final angle = _startAngle + (fraction * _sweepAngle);
      final isMajor = (temp - minTemp.toInt()) % majorStep == 0;

      final innerR = isMajor ? majorTickInner : minorTickInner;
      final p1 = Offset(
        center.dx + innerR * math.cos(angle),
        center.dy + innerR * math.sin(angle),
      );
      final p2 = Offset(
        center.dx + tickOuterRadius * math.cos(angle),
        center.dy + tickOuterRadius * math.sin(angle),
      );

      canvas.drawLine(p1, p2, isMajor ? majorTickPaint : minorTickPaint);

      if (isMajor) {
        final textPainter = TextPainter(
          text: TextSpan(
            text: '$temp',
            style: TextStyle(
              color: temp == 25
                  ? const Color(
                      0xFF66BB6A,
                    ) // Subtle highlight near 24°C room temp
                  : const Color(0xFFD5DAE2),
              fontSize: radius * 0.075,
              fontWeight: FontWeight.w600,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();

        final labelOffset = Offset(
          center.dx + labelRadius * math.cos(angle) - textPainter.width / 2,
          center.dy + labelRadius * math.sin(angle) - textPainter.height / 2,
        );
        textPainter.paint(canvas, labelOffset);
      }
    }

    // Center top °C unit indicator
    final unitPainter = TextPainter(
      text: TextSpan(
        text: '°C',
        style: TextStyle(
          color: const Color(0xFF8C95A4),
          fontSize: radius * 0.09,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    unitPainter.paint(
      canvas,
      Offset(
        center.dx - unitPainter.width / 2,
        center.dy - radius * 0.30 - unitPainter.height / 2,
      ),
    );
  }

  void _drawHumidityReadout(Canvas canvas, Offset center, double radius) {
    // Positioned at the bottom gap where "+23" sits in the reference image
    final boxWidth = radius * 0.56;
    final boxHeight = radius * 0.24;
    final boxCenter = Offset(center.dx, center.dy + radius * 0.52);
    final boxRect = Rect.fromCenter(
      center: boxCenter,
      width: boxWidth,
      height: boxHeight,
    );

    final rrect = RRect.fromRectAndRadius(
      boxRect,
      Radius.circular(radius * 0.04),
    );

    // Recessed LCD screen background
    final bgPaint = Paint()..color = const Color(0xFF0E1311);
    final borderPaint = Paint()
      ..color = const Color(0xFF323842)
      ..style = PaintingStyle.stroke
      ..strokeWidth = radius * 0.01;

    canvas.drawRRect(rrect, bgPaint);
    canvas.drawRRect(rrect, borderPaint);

    // Humidity value text (e.g., "58%")
    final humidityText = humidity == null
        ? '--%'
        : '${humidity!.toStringAsFixed(0)}%';
    final valuePainter = TextPainter(
      text: TextSpan(
        text: humidityText,
        style: TextStyle(
          color: const Color(0xFF4DD0E1),
          fontSize: radius * 0.13,
          fontWeight: FontWeight.w700,
          fontFamily: 'monospace',
          letterSpacing: 1.2,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    valuePainter.paint(
      canvas,
      Offset(
        boxCenter.dx - valuePainter.width / 2,
        boxCenter.dy - valuePainter.height / 2,
      ),
    );

    // Small "HUMIDITY" sub-label directly below the readout box
    final subLabelPainter = TextPainter(
      text: TextSpan(
        text: 'HUMIDITY',
        style: TextStyle(
          color: const Color(0xFF7B84FF),
          fontSize: radius * 0.055,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.5,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    subLabelPainter.paint(
      canvas,
      Offset(
        center.dx - subLabelPainter.width / 2,
        boxRect.bottom + radius * 0.035,
      ),
    );
  }

  void _drawNeedle(Canvas canvas, Offset center, double radius) {
    final fraction = (temperature - minTemp) / (maxTemp - minTemp);
    final angle = _startAngle + (fraction * _sweepAngle);

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);

    // Tapered pointer needle
    final needleLength = radius * 0.65;
    final tailLength = radius * 0.16;
    final baseHalfWidth = radius * 0.028;

    final needlePath = Path()
      ..moveTo(-tailLength, -baseHalfWidth * 0.7)
      ..lineTo(needleLength, 0)
      ..lineTo(-tailLength, baseHalfWidth * 0.7)
      ..close();

    // Subtle drop shadow under needle
    canvas.drawShadow(
      needlePath,
      Colors.black.withValues(alpha: 0.6),
      4.0,
      true,
    );

    final needlePaint = Paint()
      ..color = const Color(0xFFF5F7FA)
      ..style = PaintingStyle.fill;
    canvas.drawPath(needlePath, needlePaint);

    canvas.restore();

    // Center pivot cap
    final capOuterPaint = Paint()..color = const Color(0xFF2C313A);
    final capInnerPaint = Paint()..color = const Color(0xFFD68D54);

    canvas.drawCircle(center, radius * 0.075, capOuterPaint);
    canvas.drawCircle(center, radius * 0.035, capInnerPaint);
  }

  @override
  bool shouldRepaint(covariant _IoTGaugePainter oldDelegate) {
    return oldDelegate.temperature != temperature ||
        oldDelegate.hasTemperature != hasTemperature ||
        oldDelegate.humidity != humidity ||
        oldDelegate.minTemp != minTemp ||
        oldDelegate.maxTemp != maxTemp;
  }
}
