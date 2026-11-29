import 'package:material_ui/material_ui.dart';

/// Core color tokens for the NEXUS PIG dark emerald design system.
abstract final class NexusColors {
  /// Deep obsidian-green app background (`#050806`).
  static const Color background = Color(0xFF050806);

  /// Primary card and container surface (`#101A13`).
  static const Color surface = Color(0xFF101A13);

  /// Elevated container and modal surface (`#15251A`).
  static const Color elevatedSurface = Color(0xFF15251A);

  /// Highlighted surface tint for active chips and subtle cards (`#1B3022`).
  static const Color surfaceHighlight = Color(0xFF1B3022);

  /// Subtle structural border (`#1F3325`).
  static const Color border = Color(0xFF1F3325);

  /// Primary emerald brand accent (`#22C55E`).
  static const Color primary = Color(0xFF22C55E);

  /// High-luminance neon-emerald accent (`#76F7A0`).
  static const Color brightAccent = Color(0xFF76F7A0);

  /// Primary high-contrast foreground text (`#F0FFF4`).
  static const Color textPrimary = Color(0xFFF0FFF4);

  /// Secondary body and label text (`#91AA99`).
  static const Color textSecondary = Color(0xFF91AA99);

  /// Muted / disabled text and icons (`#5A7362`).
  static const Color textMuted = Color(0xFF5A7362);

  /// Semantic error color (`#F87171`).
  static const Color error = Color(0xFFF87171);

  /// Dark foreground used on top of bright emerald buttons for WCAG AAA contrast.
  static const Color onPrimary = Color(0xFF050806);
}
