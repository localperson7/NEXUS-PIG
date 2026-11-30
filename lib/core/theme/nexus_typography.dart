import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';

/// Typography hierarchy pairing NotoSans (UI & display) with JetBrainsMono
/// (currency tags & numeric metadata). Uses w400/w500 primarily (w600 max).
abstract final class NexusTypography {
  static const String sansFamily = 'NotoSans';
  static const String monoFamily = 'JetBrainsMono';
  static const List<String> sansFallback = <String>[monoFamily];

  static const List<FontFeature> tabularFeatures = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  static const TextStyle displayAmount = TextStyle(
    fontFamily: sansFamily,
    fontFamilyFallback: sansFallback,
    fontSize: 40,
    fontWeight: FontWeight.w500,
    height: 1.05,
    letterSpacing: -1.2,
    color: NexusColors.textPrimary,
    fontFeatures: tabularFeatures,
  );

  static const TextStyle currencyTag = TextStyle(
    fontFamily: monoFamily,
    fontSize: 16,
    fontWeight: FontWeight.w500,
    height: 1.2,
    color: NexusColors.textMuted,
    fontFeatures: tabularFeatures,
  );

  static const TextStyle headlineMedium = TextStyle(
    fontFamily: sansFamily,
    fontFamilyFallback: sansFallback,
    fontSize: 20,
    fontWeight: FontWeight.w500,
    height: 1.25,
    letterSpacing: -0.3,
    color: NexusColors.textPrimary,
  );

  static const TextStyle titleMedium = TextStyle(
    fontFamily: sansFamily,
    fontFamilyFallback: sansFallback,
    fontSize: 16,
    fontWeight: FontWeight.w500,
    height: 1.3,
    color: NexusColors.textPrimary,
  );

  static const TextStyle sectionLabel = TextStyle(
    fontFamily: sansFamily,
    fontFamilyFallback: sansFallback,
    fontSize: 13,
    fontWeight: FontWeight.w500,
    height: 1.3,
    color: NexusColors.textSecondary,
  );

  static const TextStyle bodyMedium = TextStyle(
    fontFamily: sansFamily,
    fontFamilyFallback: sansFallback,
    fontSize: 14,
    fontWeight: FontWeight.w400,
    height: 1.45,
    color: NexusColors.textSecondary,
  );

  static const TextStyle bodySmall = TextStyle(
    fontFamily: sansFamily,
    fontFamilyFallback: sansFallback,
    fontSize: 13,
    fontWeight: FontWeight.w400,
    height: 1.35,
    color: NexusColors.textSecondary,
    fontFeatures: tabularFeatures,
  );

  static const TextStyle caption = TextStyle(
    fontFamily: sansFamily,
    fontFamilyFallback: sansFallback,
    fontSize: 11,
    fontWeight: FontWeight.w400,
    height: 1.3,
    color: NexusColors.textMuted,
  );

  static const TextStyle numericSmall = TextStyle(
    fontFamily: sansFamily,
    fontFamilyFallback: sansFallback,
    fontSize: 13,
    fontWeight: FontWeight.w500,
    height: 1.3,
    color: NexusColors.textPrimary,
    fontFeatures: tabularFeatures,
  );

  static const TextStyle monoMeta = TextStyle(
    fontFamily: monoFamily,
    fontSize: 12,
    fontWeight: FontWeight.w400,
    height: 1.3,
    color: NexusColors.textMuted,
    fontFeatures: tabularFeatures,
  );

  static const TextStyle monoAccent = TextStyle(
    fontFamily: monoFamily,
    fontSize: 12,
    fontWeight: FontWeight.w500,
    height: 1.3,
    color: NexusColors.primary,
    fontFeatures: tabularFeatures,
  );

  static const TextStyle brandWordmark = TextStyle(
    fontFamily: sansFamily,
    fontSize: 16,
    fontWeight: FontWeight.w600,
    height: 1.15,
    letterSpacing: 0.4,
    color: NexusColors.textPrimary,
  );

  static const TextStyle brandTagline = TextStyle(
    fontFamily: sansFamily,
    fontSize: 11,
    fontWeight: FontWeight.w400,
    height: 1.25,
    color: NexusColors.textMuted,
  );

  static TextTheme get textTheme => const TextTheme(
    displaySmall: displayAmount,
    headlineMedium: headlineMedium,
    titleMedium: titleMedium,
    bodyMedium: bodyMedium,
    bodySmall: bodySmall,
    labelMedium: monoMeta,
  );
}
