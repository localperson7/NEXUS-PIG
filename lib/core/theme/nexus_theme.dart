import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';

/// Material 3 dark theme for NEXUS PIG.
abstract final class NexusTheme {
  static ThemeData get dark {
    const colorScheme = ColorScheme(
      brightness: Brightness.dark,
      primary: NexusColors.primary,
      onPrimary: NexusColors.onPrimary,
      secondary: NexusColors.brightAccent,
      onSecondary: NexusColors.onPrimary,
      error: NexusColors.error,
      onError: NexusColors.onPrimary,
      surface: NexusColors.surface,
      onSurface: NexusColors.textPrimary,
      surfaceContainerHighest: NexusColors.elevatedSurface,
      onSurfaceVariant: NexusColors.textSecondary,
      outline: NexusColors.border,
      outlineVariant: NexusColors.surfaceHighlight,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: NexusColors.background,
      canvasColor: NexusColors.background,
      textTheme: NexusTypography.textTheme,
      cardTheme: const CardThemeData(
        color: NexusColors.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: NexusRadii.borderLg,
          side: BorderSide(color: NexusColors.border),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: NexusColors.elevatedSurface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: NexusColors.elevatedSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(NexusRadii.xl),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: NexusColors.primary,
          foregroundColor: NexusColors.onPrimary,
          minimumSize: const Size(double.infinity, 56),
          shape: const RoundedRectangleBorder(
            borderRadius: NexusRadii.borderMd,
          ),
          textStyle: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.1,
          ),
          elevation: 0,
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: NexusColors.elevatedSurface,
        contentTextStyle: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: NexusColors.textPrimary,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: NexusRadii.borderMd,
          side: BorderSide(color: NexusColors.border),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: NexusColors.border,
        thickness: 1,
        space: 1,
      ),
    );
  }
}
