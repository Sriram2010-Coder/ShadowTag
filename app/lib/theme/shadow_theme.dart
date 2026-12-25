import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:google_fonts/google_fonts.dart';

class ShadowTheme {
  // Scram-inspired Signal Red + Warm Espresso-Black palette
  static const Color signalRed = Color(0xFFFF2E23);
  static const Color signalRedSoft = Color(0xFF3A1613);
  static const Color bg = Color(0xFF0E0B0A);
  static const Color surface = Color(0xFF1A1514);
  static const Color surfaceElevated = Color(0xFF261F1D);
  static const Color glass = Color(0xEB151110);
  static const Color border = Color(0xFF2E2624);
  static const Color borderBright = Color(0xFF423633);

  // Accents
  static const Color runnerAccent = Color(0xFF2EE59D);
  static const Color runnerDeep = Color(0xFF17B877);
  static const Color hunterAccent = Color(0xFFFF453A);
  static const Color hunterDeep = Color(0xFFD62828);
  static const Color fitnessLime = Color(0xFFB8FF3B);
  static const Color warningAmber = Color(0xFFFFB703);
  static const Color tacticalViolet = Color(0xFF9B5DE5);
  static const Color textPrimary = Color(0xFFF8F5F3);
  static const Color textSecondary = Color(0xFFA69893);

  // ── Distinct Multi-Font System ──
  static TextStyle brandFont({
    double size = 17,
    Color color = Colors.white,
    double letterSpacing = 1.6,
  }) =>
      GoogleFonts.blackOpsOne(
        fontSize: size,
        color: color,
        letterSpacing: letterSpacing,
      );

  static TextStyle heroFont({
    double size = 34,
    Color color = textPrimary,
    double height = 1.0,
    double letterSpacing = -1.0,
  }) =>
      GoogleFonts.syne(
        fontSize: size,
        fontWeight: FontWeight.w800,
        color: color,
        height: height,
        letterSpacing: letterSpacing,
      );

  static TextStyle modeTitleFont({
    double size = 20,
    Color color = Colors.white,
  }) =>
      GoogleFonts.bricolageGrotesque(
        fontSize: size,
        fontWeight: FontWeight.w800,
        color: color,
        letterSpacing: -0.3,
      );

  static TextStyle monoFont({
    double size = 24,
    Color color = textPrimary,
    FontWeight weight = FontWeight.w800,
    double letterSpacing = 0.0,
  }) =>
      GoogleFonts.jetBrainsMono(
        fontSize: size,
        fontWeight: weight,
        color: color,
        letterSpacing: letterSpacing,
      );

  static TextStyle buttonFont({
    double size = 15,
    Color color = Colors.white,
    FontWeight weight = FontWeight.w700,
  }) =>
      GoogleFonts.outfit(
        fontSize: size,
        fontWeight: weight,
        color: color,
        letterSpacing: 0.2,
      );

  static TextStyle bodyFont({
    double size = 14,
    Color color = textSecondary,
    FontWeight weight = FontWeight.w500,
    double height = 1.35,
  }) =>
      GoogleFonts.plusJakartaSans(
        fontSize: size,
        fontWeight: weight,
        color: color,
        height: height,
      );

  static TextStyle badgeFont({
    double size = 10,
    Color color = Colors.white,
    double letterSpacing = 1.2,
  }) =>
      GoogleFonts.spaceGrotesk(
        fontSize: size,
        fontWeight: FontWeight.w700,
        color: color,
        letterSpacing: letterSpacing,
      );

  static ThemeData dark() {
    final baseTextTheme = ThemeData(brightness: Brightness.dark).textTheme;
    final bodyTheme = GoogleFonts.plusJakartaSansTextTheme(baseTextTheme).apply(
      bodyColor: textPrimary,
      displayColor: textPrimary,
    );

    return ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: bg,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
      textTheme: bodyTheme,
      primaryTextTheme: bodyTheme,
      colorScheme: const ColorScheme.dark(
        surface: surface,
        primary: signalRed,
        secondary: warningAmber,
        error: hunterAccent,
        onSurface: textPrimary,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        titleTextStyle: GoogleFonts.bricolageGrotesque(
          color: textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceElevated,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 15,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: signalRed, width: 1.6),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: signalRed,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: GoogleFonts.outfit(
            fontWeight: FontWeight.w700,
            fontSize: 15,
            letterSpacing: 0.2,
          ),
        ),
      ),
    );
  }
}

/// Built-in dark tactical coordinate grid so maps stay playable 100% offline.
class OfflineMapBackdrop extends StatelessWidget {
  const OfflineMapBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _OfflineGridPainter(),
      child: const SizedBox.expand(),
    );
  }
}

class _OfflineGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF12100F),
    );
    final fine = Paint()
      ..color = const Color(0x14FFFFFF)
      ..strokeWidth = 0.8;
    const step = 36.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), fine);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), fine);
    }
    final major = Paint()
      ..color = const Color(0x22FF2E23)
      ..strokeWidth = 1.1;
    const mStep = 144.0;
    for (double x = 0; x < size.width; x += mStep) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), major);
    }
    for (double y = 0; y < size.height; y += mStep) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), major);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Free dark OpenStreetMap OR free Esri World Imagery Satellite tiles — zero API keys.
Widget buildDarkOsmTileLayer({bool satellite = false}) {
  if (satellite) {
    return TileLayer(
      urlTemplate:
          'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
      userAgentPackageName: 'com.shadowtag.app',
      panBuffer: 0,
      keepBuffer: 2,
      maxNativeZoom: 18,
      evictErrorTileStrategy: EvictErrorTileStrategy.notVisible,
      errorTileCallback: (_, __, ___) {},
    );
  }
  return ColorFiltered(
    colorFilter: const ColorFilter.matrix(<double>[
      -0.88, 0, 0, 0, 224,
      0, -0.88, 0, 0, 220,
      0, 0, -0.88, 0, 218,
      0, 0, 0, 1, 0,
    ]),
    child: TileLayer(
      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
      userAgentPackageName: 'com.shadowtag.app',
      panBuffer: 0,
      keepBuffer: 2,
      maxNativeZoom: 18,
      evictErrorTileStrategy: EvictErrorTileStrategy.notVisible,
      errorTileCallback: (_, __, ___) {},
    ),
  );
}

class PingBadge extends StatelessWidget {
  final int? latencyMs;
  final bool connected;
  final VoidCallback? onTap;

  const PingBadge({
    super.key,
    required this.latencyMs,
    this.connected = true,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final ms = latencyMs;
    final Color color;
    final IconData icon;
    final String label;

    if (!connected) {
      color = ShadowTheme.signalRed;
      icon = Icons.wifi_off_rounded;
      label = 'OFFLINE';
    } else if (ms == null) {
      color = ShadowTheme.textSecondary;
      icon = Icons.signal_cellular_alt_rounded;
      label = '-- ms';
    } else if (ms < 150) {
      color = ShadowTheme.runnerAccent;
      icon = Icons.signal_cellular_alt_rounded;
      label = '$ms ms';
    } else if (ms < 450) {
      color = ShadowTheme.warningAmber;
      icon = Icons.signal_cellular_alt_2_bar_rounded;
      label = '$ms ms';
    } else {
      color = ShadowTheme.signalRed;
      icon = Icons.signal_cellular_alt_1_bar_rounded;
      label = '$ms ms';
    }

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: ShadowTheme.glass,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: color.withValues(alpha: connected ? 0.55 : 0.8),
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: ShadowTheme.monoFont(
                size: 11,
                color: color,
                letterSpacing: 0.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class TacticalPanel extends StatelessWidget {
  final Widget child;
  final Color accentColor;
  final EdgeInsetsGeometry padding;

  const TacticalPanel({
    super.key,
    required this.child,
    this.accentColor = ShadowTheme.border,
    this.padding = const EdgeInsets.all(16),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: ShadowTheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accentColor),
      ),
      child: child,
    );
  }
}

class RadarRingPainter extends CustomPainter {
  final Color color;

  const RadarRingPainter({this.color = Colors.white});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.88, size.height * 0.35);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = color.withValues(alpha: 0.28);

    canvas.drawCircle(center, 46, paint);
    canvas.drawCircle(center, 82, paint);
    canvas.drawCircle(center, 118, paint);

    final dashPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..color = color.withValues(alpha: 0.5);
    const dashCount = 24;
    for (var i = 0; i < dashCount; i += 2) {
      final start = (i * 2 * math.pi) / dashCount;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: 64),
        start,
        (math.pi * 2) / (dashCount * 1.4),
        false,
        dashPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant RadarRingPainter oldDelegate) =>
      oldDelegate.color != color;
}
