import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/theme/nexus_theme_id.dart';

/// Semantic colors for Material components, custom widgets and painters.
@immutable
class NexusColors extends ThemeExtension<NexusColors> {
  const NexusColors._({
    required this.background,
    required this.navSurface,
    required this.surface,
    required this.elevatedSurface,
    required this.surfaceHighlight,
    required this.primary,
    required this.brightAccent,
    required this.ctaBackground,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.liquidMid,
    required this.liquidDeep,
  });

  final Color background;
  final Color navSurface;
  final Color surface;
  final Color elevatedSurface;
  final Color surfaceHighlight;
  final Color primary;
  final Color brightAccent;
  final Color ctaBackground;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color liquidMid;
  final Color liquidDeep;

  // Near-black foreground on the light primary and call-to-action fills.
  Color get ctaForeground => const Color(0xFF0A0B0B);

  Color get hairline => const Color(0x14FFFFFF);
  Color get hairlineSubtle => const Color(0x0FFFFFFF);
  Color get navHairline => const Color(0x12FFFFFF);

  // Financial and form status colors retain their meaning in every theme.
  Color get error => const Color(0xFFFF858D);
  Color get warning => const Color(0xFFF59E0B);

  static const _palettes = <NexusThemeId, NexusColors>{
    NexusThemeId.emerald: NexusColors._(
      background: Color(0xFF111513),
      navSurface: Color(0xFF0E1010),
      surface: Color(0xFF171B19),
      elevatedSurface: Color(0xFF1F2522),
      surfaceHighlight: Color(0xFF292F2C),
      primary: Color(0xFF30C78B),
      brightAccent: Color(0xFF93F4BF),
      ctaBackground: Color(0xFFF2F4F3),
      textPrimary: Color(0xFFF2F4F3),
      textSecondary: Color(0xFFA8B2AD),
      textMuted: Color(0xFF9AA39E),
      liquidMid: Color(0xFF189A68),
      liquidDeep: Color(0xFF104D39),
    ),
    NexusThemeId.amethyst: NexusColors._(
      background: Color(0xFF17131F),
      navSurface: Color(0xFF1B1624),
      surface: Color(0xFF211B2C),
      elevatedSurface: Color(0xFF2B2338),
      surfaceHighlight: Color(0xFF352B46),
      primary: Color(0xFFA78BFA),
      brightAccent: Color(0xFFD5C1FF),
      ctaBackground: Color(0xFFA78BFA),
      textPrimary: Color(0xFFF5F1FC),
      textSecondary: Color(0xFFBAB0CC),
      textMuted: Color(0xFFAFA5C1),
      liquidMid: Color(0xFF7952D9),
      liquidDeep: Color(0xFF3B236F),
    ),
    NexusThemeId.crimson: NexusColors._(
      background: Color(0xFF1B1215),
      navSurface: Color(0xFF1F1519),
      surface: Color(0xFF281B20),
      elevatedSurface: Color(0xFF2C1E24),
      surfaceHighlight: Color(0xFF332129),
      primary: Color(0xFFF16C73),
      brightAccent: Color(0xFFFFACA7),
      ctaBackground: Color(0xFFF16C73),
      textPrimary: Color(0xFFFCF1F3),
      textSecondary: Color(0xFFCEB0B7),
      textMuted: Color(0xFFC1A5AC),
      liquidMid: Color(0xFFC74857),
      liquidDeep: Color(0xFF692A39),
    ),
    NexusThemeId.ocean: NexusColors._(
      background: Color(0xFF101722),
      navSurface: Color(0xFF111C29),
      surface: Color(0xFF182232),
      elevatedSurface: Color(0xFF1D2839),
      surfaceHighlight: Color(0xFF222D41),
      primary: Color(0xFF5B9CF6),
      brightAccent: Color(0xFF99CAFF),
      ctaBackground: Color(0xFF5B9CF6),
      textPrimary: Color(0xFFECF4FE),
      textSecondary: Color(0xFFACBED5),
      textMuted: Color(0xFFA4B5CB),
      liquidMid: Color(0xFF397ACB),
      liquidDeep: Color(0xFF20436E),
    ),
    NexusThemeId.monochrome: NexusColors._(
      background: Color(0xFF141414),
      navSurface: Color(0xFF171717),
      surface: Color(0xFF1D1D1D),
      elevatedSurface: Color(0xFF262626),
      surfaceHighlight: Color(0xFF303030),
      primary: Color(0xFFE5E7EB),
      brightAccent: Color(0xFFFFFFFF),
      ctaBackground: Color(0xFFE5E7EB),
      textPrimary: Color(0xFFF5F5F5),
      textSecondary: Color(0xFFBFBFC1),
      textMuted: Color(0xFFAFAFB4),
      liquidMid: Color(0xFFAAAEB5),
      liquidDeep: Color(0xFF52555B),
    ),
  };

  static NexusColors forTheme(NexusThemeId theme) => _palettes[theme]!;

  @override
  NexusColors copyWith({
    Color? background,
    Color? navSurface,
    Color? surface,
    Color? elevatedSurface,
    Color? surfaceHighlight,
    Color? primary,
    Color? brightAccent,
    Color? ctaBackground,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? liquidMid,
    Color? liquidDeep,
  }) => NexusColors._(
    background: background ?? this.background,
    navSurface: navSurface ?? this.navSurface,
    surface: surface ?? this.surface,
    elevatedSurface: elevatedSurface ?? this.elevatedSurface,
    surfaceHighlight: surfaceHighlight ?? this.surfaceHighlight,
    primary: primary ?? this.primary,
    brightAccent: brightAccent ?? this.brightAccent,
    ctaBackground: ctaBackground ?? this.ctaBackground,
    textPrimary: textPrimary ?? this.textPrimary,
    textSecondary: textSecondary ?? this.textSecondary,
    textMuted: textMuted ?? this.textMuted,
    liquidMid: liquidMid ?? this.liquidMid,
    liquidDeep: liquidDeep ?? this.liquidDeep,
  );

  @override
  NexusColors lerp(covariant NexusColors? other, double t) {
    if (other == null || t == 0) return this;
    if (t == 1) return other;
    return NexusColors._(
      background: Color.lerp(background, other.background, t)!,
      navSurface: Color.lerp(navSurface, other.navSurface, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      elevatedSurface: Color.lerp(elevatedSurface, other.elevatedSurface, t)!,
      surfaceHighlight: Color.lerp(
        surfaceHighlight,
        other.surfaceHighlight,
        t,
      )!,
      primary: Color.lerp(primary, other.primary, t)!,
      brightAccent: Color.lerp(brightAccent, other.brightAccent, t)!,
      ctaBackground: Color.lerp(ctaBackground, other.ctaBackground, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      liquidMid: Color.lerp(liquidMid, other.liquidMid, t)!,
      liquidDeep: Color.lerp(liquidDeep, other.liquidDeep, t)!,
    );
  }
}

extension NexusColorContext on BuildContext {
  NexusColors get nexusColors =>
      Theme.of(this).extension<NexusColors>() ??
      NexusColors.forTheme(NexusThemeId.emerald);
}
