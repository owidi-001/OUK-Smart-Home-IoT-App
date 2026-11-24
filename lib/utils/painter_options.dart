import 'dart:ui' as ui show BlurStyle, MaskFilter;

import 'package:flutter/material.dart';
import 'dart:math' as math;



// ─────────────────────────────────────────────────────────────────────────────
// DOT GRID PAINTER
// Shared decorative background. Vary color/spacing/radius per page for
// visual continuity without identical screens.
// ─────────────────────────────────────────────────────────────────────────────

class DotGridPainter extends CustomPainter {
  const DotGridPainter({
    required this.color,
    this.spacing = 28.0,
    this.radius = 1.2,
    this.brightness = Brightness.light,
  });

  final Color color;
  final double spacing;
  final double radius;

  /// Pass [theme.brightness] so the painter can shift dark colours toward
  /// white in dark mode. A near-black secondary like #111827 would otherwise
  /// be invisible on a dark scaffold background.
  final Brightness brightness;

  // In dark mode lerp 70 % toward white — preserves hue tint while ensuring
  // any colour, including near-black, is visible on a dark background.
  Color get _effectiveColor => brightness == Brightness.dark
      ? Color.lerp(
          color,
          Colors.white.withAlpha((color.a * 255.0).round().clamp(0, 255)),
          0.7,
        )!
      : color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = _effectiveColor
      ..style = PaintingStyle.fill;

    for (double x = spacing; x < size.width; x += spacing) {
      for (double y = spacing; y < size.height; y += spacing) {
        canvas.drawCircle(Offset(x, y), radius, paint);
      }
    }
  }

  @override
  bool shouldRepaint(DotGridPainter old) =>
      old.color != color ||
      old.spacing != spacing ||
      old.radius != radius ||
      old.brightness != brightness;
}


class AmbientLightingPainter extends CustomPainter {
  const AmbientLightingPainter({
    required this.color,
    this.secondaryColor,
    this.intensity = 0.12,
    this.brightness = Brightness.light,
  });

  final Color color;
  final Color? secondaryColor;
  final double intensity;
  final Brightness brightness;

  @override
  void paint(Canvas canvas, Size size) {
    final primary = color.withValues(
      alpha: intensity.clamp(0.0, 1.0),
    );

    final secondary = (secondaryColor ?? color).withValues(
      alpha: (intensity * 0.65).clamp(0.0, 1.0),
    );

    final dark = brightness == Brightness.dark;

    void drawGlow(Offset center, double radius, Color glow) {
      final rect = Rect.fromCircle(center: center, radius: radius);

      final paint = Paint()
        ..shader = RadialGradient(
          colors: [
            glow,
            glow.withValues(alpha: 0),
          ],
        ).createShader(rect);

      canvas.drawCircle(center, radius, paint);
    }

    // Main ambient light.
    drawGlow(
      Offset(size.width * 0.85, size.height * 0.08),
      size.width * (dark ? 0.85 : 0.75),
      primary,
    );

    // Secondary light source.
    drawGlow(
      Offset(size.width * 0.05, size.height * 0.65),
      size.width * 0.65,
      secondary,
    );
  }

  @override
  bool shouldRepaint(AmbientLightingPainter old) =>
      old.color != color ||
      old.secondaryColor != secondaryColor ||
      old.intensity != intensity ||
      old.brightness != brightness;
}




class TopographicPainter extends CustomPainter {
  const TopographicPainter({
    required this.color,
    this.lineCount = 16,
    this.strokeWidth = 0.8,
    this.opacity = 0.10,
    this.brightness = Brightness.light,
  });

  final Color color;
  final int lineCount;
  final double strokeWidth;
  final double opacity;
  final Brightness brightness;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(
        alpha: opacity.clamp(0.0, 1.0),
      )
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    final center = Offset(
      size.width * 0.78,
      size.height * 0.35,
    );

    final maxRadius = math.max(size.width, size.height) * 0.85;

    for (int i = 0; i < lineCount; i++) {
      final radius = maxRadius * (0.18 + i * 0.055);

      final path = Path();

      const steps = 100;

      for (int j = 0; j <= steps; j++) {
        final angle = (j / steps) * math.pi * 2;

        final variation = 1 +
            0.12 * math.sin(angle * 3 + i * 0.35) +
            0.07 * math.cos(angle * 5 - i * 0.2);

        final r = radius * variation;

        final x = center.dx + math.cos(angle) * r;
        final y = center.dy + math.sin(angle) * r;

        if (j == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }

      path.close();
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(TopographicPainter old) =>
      old.color != color ||
      old.lineCount != lineCount ||
      old.strokeWidth != strokeWidth ||
      old.opacity != opacity ||
      old.brightness != brightness;
}


class GeometricFormsPainter extends CustomPainter {
  const GeometricFormsPainter({
    required this.color,
    this.secondaryColor,
    this.opacity = 0.08,
    this.strokeWidth = 1.2,
  });

  final Color color;
  final Color? secondaryColor;
  final double opacity;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final primary = color.withValues(
      alpha: opacity.clamp(0.0, 1.0),
    );

    final secondary = (secondaryColor ?? color).withValues(
      alpha: (opacity * 0.65).clamp(0.0, 1.0),
    );

    final fillPaint = Paint()
      ..color = primary
      ..style = PaintingStyle.fill;

    final outlinePaint = Paint()
      ..color = secondary
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    // Oversized cropped circle.
    canvas.drawCircle(
      Offset(size.width * 1.05, size.height * 0.12),
      size.width * 0.38,
      fillPaint,
    );

    // Large outlined circle.
    canvas.drawCircle(
      Offset(size.width * 1.02, size.height * 0.12),
      size.width * 0.48,
      outlinePaint,
    );

    // Secondary geometric arc.
    canvas.drawArc(
      Rect.fromCircle(
        center: Offset(size.width * 0.02, size.height * 0.85),
        radius: size.width * 0.42,
      ),
      -math.pi / 3,
      math.pi * 1.15,
      false,
      outlinePaint,
    );

    // Subtle diagonal structure.
    final path = Path()
      ..moveTo(size.width * 0.68, 0)
      ..lineTo(size.width, size.height * 0.32)
      ..moveTo(size.width * 0.78, 0)
      ..lineTo(size.width, size.height * 0.22);

    canvas.drawPath(path, outlinePaint);
  }

  @override
  bool shouldRepaint(GeometricFormsPainter old) =>
      old.color != color ||
      old.secondaryColor != secondaryColor ||
      old.opacity != opacity ||
      old.strokeWidth != strokeWidth;
}


class GrainTexturePainter extends CustomPainter {
  const GrainTexturePainter({
    required this.color,
    this.density = 1800,
    this.opacity = 0.045,
    this.seed = 42,
    this.brightness = Brightness.light,
  });

  final Color color;
  final int density;
  final double opacity;
  final int seed;
  final Brightness brightness;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final random = math.Random(seed);

    final paint = Paint()
      ..style = PaintingStyle.fill
      ..color = color.withValues(
        alpha: opacity.clamp(0.0, 1.0),
      );

    final count = (size.width * size.height * density / 100000).round();

    for (int i = 0; i < count; i++) {
      final x = random.nextDouble() * size.width;
      final y = random.nextDouble() * size.height;

      final radius = random.nextDouble() * 0.8 + 0.2;

      canvas.drawCircle(
        Offset(x, y),
        radius,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(GrainTexturePainter old) =>
      old.color != color ||
      old.density != density ||
      old.opacity != opacity ||
      old.seed != seed ||
      old.brightness != brightness;
}



class BlurredFieldsPainter extends CustomPainter {
  const BlurredFieldsPainter({
    required this.color,
    this.secondaryColor,
    this.tertiaryColor,
    this.opacity = 0.10,
    this.blurSigma = 65,
  });

  final Color color;
  final Color? secondaryColor;
  final Color? tertiaryColor;
  final double opacity;
  final double blurSigma;

  @override
  void paint(Canvas canvas, Size size) {
    void drawField({
      required Offset center,
      required double width,
      required double height,
      required Color color,
      double rotation = 0,
    }) {
      canvas.save();

      canvas.translate(center.dx, center.dy);
      canvas.rotate(rotation);

      final rect = Rect.fromCenter(
        center: Offset.zero,
        width: width,
        height: height,
      );

      final paint = Paint()
        ..color = color.withValues(
          alpha: opacity.clamp(0.0, 1.0),
        )
        ..maskFilter = ui.MaskFilter.blur(
          ui.BlurStyle.normal,
          blurSigma,
        );

      canvas.drawOval(rect, paint);

      canvas.restore();
    }

    // Primary organic field.
    drawField(
      center: Offset(size.width * 0.95, size.height * 0.10),
      width: size.width * 0.85,
      height: size.height * 0.38,
      color: color,
      rotation: -0.35,
    );

    // Secondary field.
    drawField(
      center: Offset(size.width * 0.05, size.height * 0.65),
      width: size.width * 0.75,
      height: size.height * 0.30,
      color: secondaryColor ?? color,
      rotation: 0.45,
    );

    // Small accent field.
    if (tertiaryColor != null) {
      drawField(
        center: Offset(size.width * 0.75, size.height * 0.85),
        width: size.width * 0.55,
        height: size.height * 0.22,
        color: tertiaryColor!,
        rotation: -0.2,
      );
    }
  }

  @override
  bool shouldRepaint(BlurredFieldsPainter old) =>
      old.color != color ||
      old.secondaryColor != secondaryColor ||
      old.tertiaryColor != tertiaryColor ||
      old.opacity != opacity ||
      old.blurSigma != blurSigma;
}


class ArchitecturalLinePainter extends CustomPainter {
  const ArchitecturalLinePainter({
    required this.color,
    this.opacity = 0.10,
    this.strokeWidth = 0.8,
    this.spacing = 42,
  });

  final Color color;
  final double opacity;
  final double strokeWidth;
  final double spacing;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(
        alpha: opacity.clamp(0.0, 1.0),
      )
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    final accentPaint = Paint()
      ..color = color.withValues(
        alpha: (opacity * 1.8).clamp(0.0, 1.0),
      )
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    // Horizontal architectural guides.
    for (double y = spacing; y < size.height; y += spacing * 2) {
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        paint,
      );
    }

    // Vertical architectural guides.
    for (double x = spacing; x < size.width; x += spacing * 2) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        paint,
      );
    }

    // Selective geometric connections.
    final paths = [
      Path()
        ..moveTo(size.width * 0.55, 0)
        ..lineTo(size.width * 0.55, size.height * 0.22)
        ..lineTo(size.width * 0.78, size.height * 0.22)
        ..lineTo(size.width * 0.78, size.height * 0.42),

      Path()
        ..moveTo(size.width * 0.05, size.height * 0.72)
        ..lineTo(size.width * 0.28, size.height * 0.72)
        ..lineTo(size.width * 0.28, size.height * 0.92),

      Path()
        ..moveTo(size.width * 0.85, size.height * 0.58)
        ..lineTo(size.width * 0.98, size.height * 0.58)
        ..lineTo(size.width * 0.98, size.height * 0.82),
    ];

    for (final path in paths) {
      canvas.drawPath(path, accentPaint);
    }

    // Connection nodes.
    final nodes = [
      Offset(size.width * 0.55, size.height * 0.22),
      Offset(size.width * 0.78, size.height * 0.42),
      Offset(size.width * 0.28, size.height * 0.72),
      Offset(size.width * 0.98, size.height * 0.58),
    ];

    for (final node in nodes) {
      canvas.drawCircle(node, 3, accentPaint);
      canvas.drawCircle(node, 1, accentPaint..style = PaintingStyle.fill);
      accentPaint.style = PaintingStyle.stroke;
    }
  }

  @override
  bool shouldRepaint(ArchitecturalLinePainter old) =>
      old.color != color ||
      old.opacity != opacity ||
      old.strokeWidth != strokeWidth ||
      old.spacing != spacing;
}