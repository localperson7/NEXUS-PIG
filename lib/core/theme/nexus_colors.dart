import 'package:material_ui/material_ui.dart';

/// Refined OLED-black & graphite neutral ramp with controlled emerald accent.
abstract final class NexusColors {
  /// Deep OLED black app canvas (`#0A0B0B`).
  static const Color background = Color(0xFF0A0B0B);

  /// Quiet bottom navigation bar surface (`#0E1010`).
  static const Color navSurface = Color(0xFF0E1010);

  /// Primary card surface (`#131515`).
  static const Color surface = Color(0xFF131515);

  /// Elevated controls, product artwork slot, and modal sheet (`#1B1E1E`).
  static const Color elevatedSurface = Color(0xFF1B1E1E);

  /// Subtle active/hover surface step (`#232727`).
  static const Color surfaceHighlight = Color(0xFF232727);

  /// Quiet 8% white hairline border.
  static const Color hairline = Color(0x14FFFFFF);

  /// Subtle 6% white internal divider.
  static const Color hairlineSubtle = Color(0x0FFFFFFF);

  /// Quiet 7% white top border for bottom navigation.
  static const Color navHairline = Color(0x12FFFFFF);

  /// Controlled emerald brand accent (`#22C55E`) — reserved for piggy fill,
  /// progress bar, key progress figure, and active nav indicator.
  static const Color primary = Color(0xFF22C55E);

  /// Deep emerald shade for lower liquid volume (`#0E6B35`).
  static const Color emeraldDeep = Color(0xFF0E6B35);

  /// Controlled high-luminance specular rim ONLY on liquid meniscus (`#76F7A0`).
  static const Color brightAccent = Color(0xFF76F7A0);

  /// High-craft off-white primary CTA surface on dark canvas (`#F2F4F3`).
  static const Color ctaBackground = Color(0xFFF2F4F3);

  /// Dark foreground text on off-white CTA (`#0A0B0B`, >16:1 contrast).
  static const Color ctaForeground = Color(0xFF0A0B0B);

  /// Primary foreground text (`#F2F4F3`).
  static const Color textPrimary = Color(0xFFF2F4F3);

  /// Secondary body and label text (`#9CA3A0`).
  static const Color textSecondary = Color(0xFF9CA3A0);

  /// Quiet muted metadata text (`#69706D`).
  static const Color textMuted = Color(0xFF69706D);

  /// Muted inactive navigation item foreground (`#5E6562`).
  static const Color navInactive = Color(0xFF5E6562);

  /// Semantic error color (`#E5484D`).
  static const Color error = Color(0xFFE5484D);
}
