import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';

/// Material 3 dark theme for NEXUS PIG using the refined graphite ramp and
/// local NotoSans + JetBrainsMono typography.
abstract final class NexusTheme {
  static ThemeData get dark {
    const colorScheme = ColorScheme(
      brightness: Brightness.dark,
      primary: NexusColors.primary,
      onPrimary: NexusColors.ctaForeground,
      secondary: NexusColors.brightAccent,
      onSecondary: NexusColors.ctaForeground,
      error: NexusColors.error,
      onError: NexusColors.textPrimary,
      surface: NexusColors.surface,
      onSurface: NexusColors.textPrimary,
      surfaceContainerHighest: NexusColors.elevatedSurface,
      onSurfaceVariant: NexusColors.textSecondary,
      outline: NexusColors.hairline,
      outlineVariant: NexusColors.hairlineSubtle,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      fontFamily: NexusTypography.sansFamily,
      fontFamilyFallback: NexusTypography.sansFallback,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: NexusColors.background,
      canvasColor: NexusColors.background,
      textTheme: NexusTypography.textTheme,
      cardTheme: const CardThemeData(
        color: NexusColors.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: NexusRadii.borderMd,
          side: BorderSide(color: NexusColors.hairline),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: NexusColors.elevatedSurface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: NexusColors.elevatedSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: NexusColors.ctaBackground,
          foregroundColor: NexusColors.ctaForeground,
          minimumSize: const Size(double.infinity, 50),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
          textStyle: const TextStyle(
            fontFamily: NexusTypography.sansFamily,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
          elevation: 0,
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: NexusColors.elevatedSurface,
        contentTextStyle: TextStyle(
          fontFamily: NexusTypography.sansFamily,
          fontSize: 13,
          fontWeight: FontWeight.w400,
          color: NexusColors.textPrimary,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
          side: BorderSide(color: NexusColors.hairline),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: NexusColors.hairlineSubtle,
        thickness: 1,
        space: 1,
      ),
    );
  }
}
