import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';

/// Typography hierarchy pairing NotoSans (UI & display) with JetBrainsMono
/// (currency tags & numeric metadata). Uses w400/w500 primarily (w600 max).
class NexusTypography {
  NexusTypography._(this._colors);

  static final _cache = Expando<NexusTypography>();
  factory NexusTypography(NexusColors colors) =>
      _cache[colors] ??= NexusTypography._(colors);

  final NexusColors _colors;
  static const String sansFamily = 'NotoSans';
  static const String monoFamily = 'JetBrainsMono';
  static const List<String> sansFallback = <String>[monoFamily];

  static const List<FontFeature> tabularFeatures = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  static const TextStyle _displayAmount = TextStyle(
    fontFamily: sansFamily,
    fontFamilyFallback: sansFallback,
    fontSize: 40,
    fontWeight: FontWeight.w500,
    height: 1.05,
    letterSpacing: -1.2,
    fontFeatures: tabularFeatures,
  );

  static const TextStyle _currencyTag = TextStyle(
    fontFamily: monoFamily,
    fontSize: 16,
    fontWeight: FontWeight.w500,
    height: 1.2,
    fontFeatures: tabularFeatures,
  );

  static const TextStyle _headlineMedium = TextStyle(
    fontFamily: sansFamily,
    fontFamilyFallback: sansFallback,
    fontSize: 20,
    fontWeight: FontWeight.w500,
    height: 1.25,
    letterSpacing: -0.3,
  );

  static const TextStyle _titleMedium = TextStyle(
    fontFamily: sansFamily,
    fontFamilyFallback: sansFallback,
    fontSize: 16,
    fontWeight: FontWeight.w500,
    height: 1.3,
  );

  static const TextStyle _sectionLabel = TextStyle(
    fontFamily: sansFamily,
    fontFamilyFallback: sansFallback,
    fontSize: 13,
    fontWeight: FontWeight.w500,
    height: 1.3,
  );

  static const TextStyle _bodyMedium = TextStyle(
    fontFamily: sansFamily,
    fontFamilyFallback: sansFallback,
    fontSize: 14,
    fontWeight: FontWeight.w400,
    height: 1.45,
  );

  static const TextStyle _bodySmall = TextStyle(
    fontFamily: sansFamily,
    fontFamilyFallback: sansFallback,
    fontSize: 13,
    fontWeight: FontWeight.w400,
    height: 1.35,
    fontFeatures: tabularFeatures,
  );

  static const TextStyle _caption = TextStyle(
    fontFamily: sansFamily,
    fontFamilyFallback: sansFallback,
    fontSize: 11,
    fontWeight: FontWeight.w400,
    height: 1.3,
  );

  static const TextStyle _numericSmall = TextStyle(
    fontFamily: sansFamily,
    fontFamilyFallback: sansFallback,
    fontSize: 13,
    fontWeight: FontWeight.w500,
    height: 1.3,
    fontFeatures: tabularFeatures,
  );

  static const TextStyle _monoMeta = TextStyle(
    fontFamily: monoFamily,
    fontSize: 12,
    fontWeight: FontWeight.w400,
    height: 1.3,
    fontFeatures: tabularFeatures,
  );

  static const TextStyle _monoAccent = TextStyle(
    fontFamily: monoFamily,
    fontSize: 12,
    fontWeight: FontWeight.w500,
    height: 1.3,
    fontFeatures: tabularFeatures,
  );

  static const TextStyle _brandWordmark = TextStyle(
    fontFamily: sansFamily,
    fontSize: 16,
    fontWeight: FontWeight.w600,
    height: 1.15,
    letterSpacing: 0.4,
  );

  static const TextStyle _brandTagline = TextStyle(
    fontFamily: sansFamily,
    fontSize: 11,
    fontWeight: FontWeight.w400,
    height: 1.25,
  );

  late final TextStyle displayAmount = _displayAmount.copyWith(
    color: _colors.textPrimary,
  );
  late final TextStyle currencyTag = _currencyTag.copyWith(
    color: _colors.textMuted,
  );
  late final TextStyle headlineMedium = _headlineMedium.copyWith(
    color: _colors.textPrimary,
  );
  late final TextStyle titleMedium = _titleMedium.copyWith(
    color: _colors.textPrimary,
  );
  late final TextStyle sectionLabel = _sectionLabel.copyWith(
    color: _colors.textSecondary,
  );
  late final TextStyle bodyMedium = _bodyMedium.copyWith(
    color: _colors.textSecondary,
  );
  late final TextStyle bodySmall = _bodySmall.copyWith(
    color: _colors.textSecondary,
  );
  late final TextStyle caption = _caption.copyWith(color: _colors.textMuted);
  late final TextStyle numericSmall = _numericSmall.copyWith(
    color: _colors.textPrimary,
  );
  late final TextStyle monoMeta = _monoMeta.copyWith(color: _colors.textMuted);
  late final TextStyle monoAccent = _monoAccent.copyWith(
    color: _colors.primary,
  );
  late final TextStyle brandWordmark = _brandWordmark.copyWith(
    color: _colors.textPrimary,
  );
  late final TextStyle brandTagline = _brandTagline.copyWith(
    color: _colors.textMuted,
  );
  TextTheme get textTheme => TextTheme(
    displaySmall: displayAmount,
    headlineMedium: headlineMedium,
    titleMedium: titleMedium,
    bodyMedium: bodyMedium,
    bodySmall: bodySmall,
    labelMedium: monoMeta,
  );
}

extension NexusTypeContext on BuildContext {
  NexusTypography get nexusType => NexusTypography(nexusColors);
}
