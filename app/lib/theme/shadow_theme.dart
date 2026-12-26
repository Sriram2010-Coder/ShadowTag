import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:google_fonts/google_fonts.dart';

enum AppThemeId {
  obsidianStealth('obsidian_stealth', 'Obsidian Stealth', 'Void black + Razor Crimson', false),
  phantomAcid('phantom_acid', 'Phantom Acid', 'Carbon + Electric Volt Lime', false),
  midnightOps('midnight_ops', 'Midnight Ops', 'Stealth Navy + Radar Cyan', false),
  thermalAmber('thermal_amber', 'Thermal Amber', 'Charcoal + Hazard Amber', false),
  eclipseViolet('eclipse_violet', 'Eclipse Violet', 'Deep Indigo + Plasma Violet', false),
  tacticalPaper('tactical_paper', 'Tactical Paper', 'Topo Bone + Safety Orange', true),
  liquidChrome('liquid_chrome', 'Liquid Chrome', 'Graphite + Frosted Cobalt', false),
  daylightSport('daylight_sport', 'Daylight Sport', 'Pure White + Hyper Cobalt', true);

  final String wire;
  final String name;
  final String tagline;
  final bool isLight;

  const AppThemeId(this.wire, this.name, this.tagline, this.isLight);

  static AppThemeId fromWire(String? wire) {
    for (final t in AppThemeId.values) {
      if (t.wire == wire) return t;
    }
    return AppThemeId.obsidianStealth;
  }
}

class ShadowPalette {
  final AppThemeId id;
  final Color bg;
  final Color surface;
  final Color surfaceElevated;
  final Color glass;
  final Color border;
  final Color borderBright;
  final Color accent;
  final Color accentSoft;
  final Color onAccent;
  final Color runnerAccent;
  final Color runnerDeep;
  final Color hunterAccent;
  final Color hunterDeep;
  final Color textPrimary;
  final Color textSecondary;
  final Color playCanvasBg;

  const ShadowPalette({
    required this.id,
    required this.bg,
    required this.surface,
    required this.surfaceElevated,
    required this.glass,
    required this.border,
    required this.borderBright,
    required this.accent,
    required this.accentSoft,
    required this.onAccent,
    required this.runnerAccent,
    required this.runnerDeep,
    required this.hunterAccent,
    required this.hunterDeep,
    required this.textPrimary,
    required this.textSecondary,
    required this.playCanvasBg,
  });

  bool get isLight => id.isLight;
}

class ShadowTheme {
  static final ValueNotifier<AppThemeId> themeNotifier =
      ValueNotifier<AppThemeId>(AppThemeId.obsidianStealth);

  static const Map<AppThemeId, ShadowPalette> palettes = {
    AppThemeId.obsidianStealth: ShadowPalette(
      id: AppThemeId.obsidianStealth,
      bg: Color(0xFF050506),
      surface: Color(0xFF111012),
      surfaceElevated: Color(0xFF1C1A1E),
      glass: Color(0xEB0B0A0C),
      border: Color(0xFF262328),
      borderBright: Color(0xFF3A353D),
      accent: Color(0xFFFF2E23),
      accentSoft: Color(0xFF381210),
      onAccent: Colors.white,
      runnerAccent: Color(0xFF2EE59D),
      runnerDeep: Color(0xFF17B877),
      hunterAccent: Color(0xFFFF453A),
      hunterDeep: Color(0xFFD62828),
      textPrimary: Color(0xFFF8F5F3),
      textSecondary: Color(0xFF98949E),
      playCanvasBg: Color(0xFF080709),
    ),
    AppThemeId.phantomAcid: ShadowPalette(
      id: AppThemeId.phantomAcid,
      bg: Color(0xFF090A0B),
      surface: Color(0xFF121417),
      surfaceElevated: Color(0xFF1D2025),
      glass: Color(0xEB0C0E10),
      border: Color(0xFF252930),
      borderBright: Color(0xFF3B414D),
      accent: Color(0xFFC6FF00),
      accentSoft: Color(0xFF273208),
      onAccent: Color(0xFF090A0B),
      runnerAccent: Color(0xFFC6FF00),
      runnerDeep: Color(0xFF95C400),
      hunterAccent: Color(0xFFFF3B5C),
      hunterDeep: Color(0xFFD11F41),
      textPrimary: Color(0xFFF7F9FA),
      textSecondary: Color(0xFF9AA2AC),
      playCanvasBg: Color(0xFF0B0D0F),
    ),
    AppThemeId.midnightOps: ShadowPalette(
      id: AppThemeId.midnightOps,
      bg: Color(0xFF060B14),
      surface: Color(0xFF0E1726),
      surfaceElevated: Color(0xFF17243A),
      glass: Color(0xEB08101C),
      border: Color(0xFF1D2D46),
      borderBright: Color(0xFF2E476B),
      accent: Color(0xFF00E5FF),
      accentSoft: Color(0xFF0A2E3D),
      onAccent: Color(0xFF040911),
      runnerAccent: Color(0xFF00E5FF),
      runnerDeep: Color(0xFF00A8C6),
      hunterAccent: Color(0xFFFF2E4D),
      hunterDeep: Color(0xFFD41735),
      textPrimary: Color(0xFFF2F8FF),
      textSecondary: Color(0xFF8FA6C4),
      playCanvasBg: Color(0xFF070E1A),
    ),
    AppThemeId.thermalAmber: ShadowPalette(
      id: AppThemeId.thermalAmber,
      bg: Color(0xFF0B0A09),
      surface: Color(0xFF161310),
      surfaceElevated: Color(0xFF231E18),
      glass: Color(0xEB100E0C),
      border: Color(0xFF2F2820),
      borderBright: Color(0xFF4A3F32),
      accent: Color(0xFFFF9F1C),
      accentSoft: Color(0xFF3A2609),
      onAccent: Color(0xFF0B0A09),
      runnerAccent: Color(0xFF38BDF8),
      runnerDeep: Color(0xFF0284C7),
      hunterAccent: Color(0xFFFF9F1C),
      hunterDeep: Color(0xFFD97706),
      textPrimary: Color(0xFFFAF6F0),
      textSecondary: Color(0xFFA89C8E),
      playCanvasBg: Color(0xFF0F0D0B),
    ),
    AppThemeId.eclipseViolet: ShadowPalette(
      id: AppThemeId.eclipseViolet,
      bg: Color(0xFF080612),
      surface: Color(0xFF130E24),
      surfaceElevated: Color(0xFF1E1738),
      glass: Color(0xEB0D0A1B),
      border: Color(0xFF2B224B),
      borderBright: Color(0xFF443773),
      accent: Color(0xFF8B5CF6),
      accentSoft: Color(0xFF251847),
      onAccent: Colors.white,
      runnerAccent: Color(0xFF2EE59D),
      runnerDeep: Color(0xFF17B877),
      hunterAccent: Color(0xFFF43F5E),
      hunterDeep: Color(0xFFE11D48),
      textPrimary: Color(0xFFF7F5FF),
      textSecondary: Color(0xFFA297C4),
      playCanvasBg: Color(0xFF0B0818),
    ),
    AppThemeId.tacticalPaper: ShadowPalette(
      id: AppThemeId.tacticalPaper,
      bg: Color(0xFFF5F1E8),
      surface: Color(0xFFECE6D8),
      surfaceElevated: Color(0xFFE1D9C6),
      glass: Color(0xEBF5F1E8),
      border: Color(0xFFD4CBB8),
      borderBright: Color(0xFFB5AA93),
      accent: Color(0xFFFF4F00),
      accentSoft: Color(0xFFFFE1D3),
      onAccent: Colors.white,
      runnerAccent: Color(0xFF059669),
      runnerDeep: Color(0xFF047857),
      hunterAccent: Color(0xFFFF4F00),
      hunterDeep: Color(0xFFD93F00),
      textPrimary: Color(0xFF121212),
      textSecondary: Color(0xFF5D574B),
      playCanvasBg: Color(0xFFF5F1E8),
    ),
    AppThemeId.liquidChrome: ShadowPalette(
      id: AppThemeId.liquidChrome,
      bg: Color(0xFF14161A),
      surface: Color(0xFF1E2229),
      surfaceElevated: Color(0xFF2A303A),
      glass: Color(0xEB171A20),
      border: Color(0xFF343B47),
      borderBright: Color(0xFF525D6E),
      accent: Color(0xFF2D6BFF),
      accentSoft: Color(0xFF13254F),
      onAccent: Colors.white,
      runnerAccent: Color(0xFF38BDF8),
      runnerDeep: Color(0xFF0284C7),
      hunterAccent: Color(0xFFFF453A),
      hunterDeep: Color(0xFFD62828),
      textPrimary: Color(0xFFF8FAFC),
      textSecondary: Color(0xFF94A3B8),
      playCanvasBg: Color(0xFF16191F),
    ),
    AppThemeId.daylightSport: ShadowPalette(
      id: AppThemeId.daylightSport,
      bg: Color(0xFFFFFFFF),
      surface: Color(0xFFF2F4F8),
      surfaceElevated: Color(0xFFE6EAF2),
      glass: Color(0xEBFFFFFF),
      border: Color(0xFFDCE2ED),
      borderBright: Color(0xFFB8C4D9),
      accent: Color(0xFF0057FF),
      accentSoft: Color(0xFFDCE7FF),
      onAccent: Colors.white,
      runnerAccent: Color(0xFF10B981),
      runnerDeep: Color(0xFF059669),
      hunterAccent: Color(0xFFFF3B30),
      hunterDeep: Color(0xFFD92B21),
      textPrimary: Color(0xFF0F172A),
      textSecondary: Color(0xFF64748B),
      playCanvasBg: Color(0xFFF8FAFC),
    ),
  };

  static ShadowPalette get current =>
      palettes[themeNotifier.value] ?? palettes[AppThemeId.obsidianStealth]!;

  static bool get isLight => current.isLight;
  static Color get signalRed => current.accent;
  static Color get signalRedSoft => current.accentSoft;
  static Color get onAccent => current.onAccent;
  static Color get bg => current.bg;
  static Color get surface => current.surface;
  static Color get surfaceElevated => current.surfaceElevated;
  static Color get glass => current.glass;
  static Color get border => current.border;
  static Color get borderBright => current.borderBright;
  static Color get runnerAccent => current.runnerAccent;
  static Color get runnerDeep => current.runnerDeep;
  static Color get hunterAccent => current.hunterAccent;
  static Color get hunterDeep => current.hunterDeep;
  static const Color fitnessLime = Color(0xFFB8FF3B);
  static const Color warningAmber = Color(0xFFFFB703);
  static const Color tacticalViolet = Color(0xFF9B5DE5);
  static Color get textPrimary => current.textPrimary;
  static Color get textSecondary => current.textSecondary;
  static Color get playCanvasBg => current.playCanvasBg;

  /// Bold brand display font (Black Ops One) — splash, brand title, mode badges.
  static TextStyle brandFont({
    double size = 22,
    Color? color,
    double letterSpacing = 1.6,
  }) =>
      GoogleFonts.blackOpsOne(
        fontSize: size,
        color: color ?? textPrimary,
        letterSpacing: letterSpacing,
      );

  /// Sculptural wide hero font (Syne ExtraBold) — greetings & headlines.
  static TextStyle heroFont({
    double size = 34,
    Color? color,
    double height = 1.0,
    double letterSpacing = -1.2,
  }) =>
      GoogleFonts.syne(
        fontSize: size,
        fontWeight: FontWeight.w800,
        color: color ?? textPrimary,
        height: height,
        letterSpacing: letterSpacing,
      );

  /// Sharp geometric UI title font (Space Grotesk Bold) — mode cards & headers.
  static TextStyle modeTitleFont({
    double size = 20,
    Color? color,
    double letterSpacing = -0.3,
  }) =>
      GoogleFonts.spaceGrotesk(
        fontSize: size,
        fontWeight: FontWeight.w700,
        color: color ?? Colors.white,
        letterSpacing: letterSpacing,
      );

  /// Clean modern body font (Plus Jakarta Sans) — rules, tags, actions.
  static TextStyle bodyFont({
    double size = 14,
    FontWeight weight = FontWeight.w500,
    Color? color,
    double height = 1.35,
  }) =>
      GoogleFonts.plusJakartaSans(
        fontSize: size,
        fontWeight: weight,
        color: color ?? textPrimary,
        height: height,
      );

  /// Monospace tactical telemetry font (JetBrains Mono) — timers, room codes, km.
  static TextStyle monoFont({
    double size = 24,
    Color? color,
    double letterSpacing = 1.5,
  }) =>
      GoogleFonts.jetBrainsMono(
        fontSize: size,
        fontWeight: FontWeight.w700,
        color: color ?? textPrimary,
        letterSpacing: letterSpacing,
      );

  /// High-contrast tactical badge font (Chakra Petch) — labels & status chips.
  static TextStyle badgeFont({
    double size = 10,
    Color? color,
    double letterSpacing = 1.2,
  }) =>
      GoogleFonts.chakraPetch(
        fontSize: size,
        fontWeight: FontWeight.w700,
        color: color ?? Colors.white,
        letterSpacing: letterSpacing,
      );

  /// Bold tactical button font (Space Grotesk) — CTAs & action buttons.
  static TextStyle buttonFont({
    double size = 14,
    Color? color,
    double letterSpacing = 0.4,
  }) =>
      GoogleFonts.spaceGrotesk(
        fontSize: size,
        fontWeight: FontWeight.w700,
        color: color ?? Colors.white,
        letterSpacing: letterSpacing,
      );

  static ThemeData buildTheme([AppThemeId? id]) {
    final p = palettes[id ?? themeNotifier.value] ??
        palettes[AppThemeId.obsidianStealth]!;
    final baseText = GoogleFonts.plusJakartaSansTextTheme(
      p.isLight ? ThemeData.light().textTheme : ThemeData.dark().textTheme,
    ).apply(
      bodyColor: p.textPrimary,
      displayColor: p.textPrimary,
    );

    return ThemeData(
      brightness: p.isLight ? Brightness.light : Brightness.dark,
      scaffoldBackgroundColor: p.bg,
      colorScheme: (p.isLight
              ? const ColorScheme.light()
              : const ColorScheme.dark())
          .copyWith(
        primary: p.accent,
        onPrimary: p.onAccent,
        secondary: p.runnerAccent,
        surface: p.surface,
        onSurface: p.textPrimary,
        error: p.hunterAccent,
      ),
      textTheme: baseText,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        },
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: p.bg,
        elevation: 0,
        centerTitle: true,
        foregroundColor: p.textPrimary,
      ),
      cardTheme: CardThemeData(
        color: p.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: p.border, width: 1),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: p.accent,
          foregroundColor: p.onAccent,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: GoogleFonts.plusJakartaSans(
            fontWeight: FontWeight.w800,
            fontSize: 16,
            letterSpacing: 0.2,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surfaceElevated,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: p.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: p.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: p.accent, width: 1.8),
        ),
      ),
      useMaterial3: true,
    );
  }

  /// Legacy alias kept so callers calling `ShadowTheme.dark()` keep working.
  static ThemeData dark() => buildTheme();
}

/// Built-in dark tactical coordinate grid so maps stay readable if tiles lag.
class OfflineMapBackdrop extends StatelessWidget {
  const OfflineMapBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _OfflineGridPainter(ShadowTheme.signalRed),
      child: const SizedBox.expand(),
    );
  }
}

class _OfflineGridPainter extends CustomPainter {
  final Color accent;
  const _OfflineGridPainter(this.accent);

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
      ..color = accent.withValues(alpha: 0.14)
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
  bool shouldRepaint(covariant _OfflineGridPainter oldDelegate) =>
      oldDelegate.accent != accent;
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
      color = ShadowTheme.hunterAccent;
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
      color = ShadowTheme.hunterAccent;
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
  final Color? accentColor;
  final EdgeInsetsGeometry padding;

  const TacticalPanel({
    super.key,
    required this.child,
    this.accentColor,
    this.padding = const EdgeInsets.all(16),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: ShadowTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accentColor ?? ShadowTheme.border),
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
