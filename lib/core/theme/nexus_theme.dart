import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/core/theme/nexus_theme_id.dart';

/// Material 3 dark theme for NEXUS PIG using the refined graphite ramp and
/// local NotoSans + JetBrainsMono typography.
abstract final class NexusTheme {
  static final _themes = {
    for (final theme in NexusThemeId.values) theme: _build(theme),
  };

  static ThemeData forTheme(NexusThemeId theme) => _themes[theme]!;

  static ThemeData _build(NexusThemeId theme) {
    final colors = NexusColors.forTheme(theme);
    final colorScheme = ColorScheme(
      brightness: Brightness.dark,
      primary: colors.primary,
      onPrimary: colors.ctaForeground,
      secondary: colors.brightAccent,
      onSecondary: colors.ctaForeground,
      error: colors.error,
      onError: colors.ctaForeground,
      surface: colors.surface,
      onSurface: colors.textPrimary,
      surfaceContainerLowest: colors.background,
      surfaceContainerLow: colors.navSurface,
      surfaceContainer: colors.surface,
      surfaceContainerHigh: colors.elevatedSurface,
      surfaceContainerHighest: colors.surfaceHighlight,
      onSurfaceVariant: colors.textSecondary,
      outline: colors.textMuted,
      outlineVariant: colors.hairlineSubtle,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      fontFamily: NexusTypography.sansFamily,
      fontFamilyFallback: NexusTypography.sansFallback,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: colors.background,
      canvasColor: colors.background,
      textTheme: NexusTypography(colors).textTheme,
      extensions: [colors],
      dialogTheme: DialogThemeData(
        backgroundColor: colors.elevatedSurface,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: colors.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: NexusRadii.borderMd,
          side: BorderSide(color: colors.hairline),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colors.elevatedSurface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: colors.elevatedSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: colors.ctaBackground,
          foregroundColor: colors.ctaForeground,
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
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colors.elevatedSurface,
        contentTextStyle: TextStyle(
          fontFamily: NexusTypography.sansFamily,
          fontSize: 13,
          fontWeight: FontWeight.w400,
          color: colors.textPrimary,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
          side: BorderSide(color: colors.hairline),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: colors.hairlineSubtle,
        thickness: 1,
        space: 1,
      ),
    );
  }
}
