import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';

/// Typography hierarchy for NEXUS PIG with tabular figures on all numeric styles.
abstract final class NexusTypography {
  static const List<FontFeature> tabularFeatures = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  static const TextStyle displayAmount = TextStyle(
    fontSize: 34,
    fontWeight: FontWeight.w700,
    height: 1.12,
    letterSpacing: -0.8,
    color: NexusColors.textPrimary,
    fontFeatures: tabularFeatures,
  );

  static const TextStyle headlineMedium = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w700,
    height: 1.2,
    letterSpacing: -0.35,
    color: NexusColors.textPrimary,
  );

  static const TextStyle titleLarge = TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.w700,
    height: 1.25,
    letterSpacing: -0.2,
    color: NexusColors.textPrimary,
  );

  static const TextStyle titleMedium = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w600,
    height: 1.3,
    letterSpacing: -0.1,
    color: NexusColors.textPrimary,
  );

  static const TextStyle numericMedium = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w700,
    height: 1.25,
    letterSpacing: -0.2,
    color: NexusColors.textPrimary,
    fontFeatures: tabularFeatures,
  );

  static const TextStyle numericSmall = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w600,
    height: 1.25,
    letterSpacing: -0.1,
    color: NexusColors.textPrimary,
    fontFeatures: tabularFeatures,
  );

  static const TextStyle bodyMedium = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w400,
    height: 1.45,
    color: NexusColors.textSecondary,
  );

  static const TextStyle bodySmall = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w500,
    height: 1.35,
    color: NexusColors.textSecondary,
  );

  static const TextStyle labelBold = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w600,
    height: 1.2,
    letterSpacing: 0.2,
    color: NexusColors.textPrimary,
    fontFeatures: tabularFeatures,
  );

  static const TextStyle brandWordmark = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w800,
    height: 1.1,
    letterSpacing: 1.1,
    color: NexusColors.textPrimary,
  );

  static const TextStyle brandTagline = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w500,
    height: 1.2,
    letterSpacing: 0.2,
    color: NexusColors.textSecondary,
  );

  static TextTheme get textTheme => const TextTheme(
    displaySmall: displayAmount,
    headlineMedium: headlineMedium,
    titleLarge: titleLarge,
    titleMedium: titleMedium,
    bodyMedium: bodyMedium,
    bodySmall: bodySmall,
    labelLarge: labelBold,
  );
}
