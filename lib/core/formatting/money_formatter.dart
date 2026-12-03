import 'package:nexus_pig/src/rust/api/savings.dart';

/// Deterministic, integer-only formatting for monetary amounts and progress.
///
/// Never performs floating-point arithmetic on currency values.
abstract final class MoneyFormatter {
  static String currencyCode(CurrencyDto currency) =>
      currency.name.toUpperCase();

  static const Map<String, int> currencyMinorDigits = {
    'UZS': 0,
    'USD': 2,
    'EUR': 2,
    'RUB': 2,
    'BYN': 2,
  };

  /// Formats [minorUnits] for [currency] without the trailing currency code.
  ///
  /// Examples:
  /// - `formatNumberOnly(4250000, CurrencyDto.uzs)` -> `'4 250 000'`
  /// - `formatNumberOnly(125050, CurrencyDto.usd)` -> `'1 250.50'`
  static String formatNumberOnly(int minorUnits, CurrencyDto currency) {
    final isNegative = minorUnits < 0;
    final absMinor = isNegative ? -minorUnits : minorUnits;
    final sign = isNegative ? '-' : '';

    switch (currency) {
      case CurrencyDto.uzs:
        return '$sign${_groupThousands(absMinor)}';
      case CurrencyDto.usd:
      case CurrencyDto.eur:
      case CurrencyDto.rub:
      case CurrencyDto.byn:
        final major = absMinor ~/ 100;
        final fraction = (absMinor % 100).toString().padLeft(2, '0');
        return '$sign${_groupThousands(major)}.$fraction';
    }
  }

  /// Formats [minorUnits] for [currency] using space-separated thousands.
  ///
  /// Examples:
  /// - `formatAmount(4250000, CurrencyDto.uzs)` -> `'4 250 000 UZS'`
  /// - `formatAmount(125050, CurrencyDto.usd)` -> `'1 250.50 USD'`
  /// - `formatAmount(125050, CurrencyDto.eur)` -> `'1 250.50 EUR'`
  static String formatAmount(int minorUnits, CurrencyDto currency) {
    return '${formatNumberOnly(minorUnits, currency)} ${currencyCode(currency)}';
  }

  /// Formats basis points (`10_000` = `100%`) using integer-only math.
  ///
  /// Whole percentages omit the decimal point (`2500 -> "25%"`), while
  /// fractional values show one decimal place (`2550 -> "25.5%"`).
  static String formatProgressBps(int bps) {
    final safeBps = bps < 0 ? 0 : bps;
    if (safeBps % 100 == 0) {
      return '${safeBps ~/ 100}%';
    }
    final roundedTenths = (safeBps + 5) ~/ 10;
    final whole = roundedTenths ~/ 10;
    final tenth = roundedTenths % 10;
    if (tenth == 0) {
      return '$whole%';
    }
    return '$whole.$tenth%';
  }

  /// Russian pluralization for goal count (`1 цель`, `2 цели`, `5 целей`).
  static String formatGoalCountRu(int count) {
    final absCount = count < 0 ? -count : count;
    final mod100 = absCount % 100;
    final mod10 = absCount % 10;
    if (mod100 >= 11 && mod100 <= 14) {
      return '$count целей';
    }
    if (mod10 == 1) {
      return '$count цель';
    }
    if (mod10 >= 2 && mod10 <= 4) {
      return '$count цели';
    }
    return '$count целей';
  }

  /// Russian pluralization for active goal count (`1 активная цель`, `2 активные цели`, `5 активных целей`).
  static String formatActiveGoalCountRu(int count) {
    final absCount = count < 0 ? -count : count;
    final mod100 = absCount % 100;
    final mod10 = absCount % 10;
    if (mod100 >= 11 && mod100 <= 14) {
      return '$count активных целей';
    }
    if (mod10 == 1) {
      return '$count активная цель';
    }
    if (mod10 >= 2 && mod10 <= 4) {
      return '$count активные цели';
    }
    return '$count активных целей';
  }

  static const List<String> _ruMonthsShort = <String>[
    'янв',
    'фев',
    'мар',
    'апр',
    'мая',
    'июн',
    'июл',
    'авг',
    'сен',
    'окт',
    'ноя',
    'дек',
  ];

  /// Formats a calendar date in concise Russian (`15 дек 2026`).
  static String formatDeadlineRu(DateTime deadline) {
    final month = _ruMonthsShort[(deadline.month - 1).clamp(0, 11)];
    return '${deadline.day} $month ${deadline.year}';
  }

  /// Formats a transaction timestamp in local time (`30 ноя, 19:15`).
  static String formatTransactionDateTimeRu(DateTime timestamp) {
    final local = timestamp.toLocal();
    final month = _ruMonthsShort[(local.month - 1).clamp(0, 11)];
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '${local.day} $month, $hour:$minute';
  }

  /// Russian pluralization for transaction count (`0 записей`, `1 запись`, `2 записи`, `5 записей`).
  static String formatTransactionCountRu(int count) {
    final absCount = count < 0 ? -count : count;
    final formatted = formatNumberOnly(count, CurrencyDto.uzs);
    final mod100 = absCount % 100;
    final mod10 = absCount % 10;
    if (mod100 >= 11 && mod100 <= 14) {
      return '$formatted записей';
    }
    if (mod10 == 1) {
      return '$formatted запись';
    }
    if (mod10 >= 2 && mod10 <= 4) {
      return '$formatted записи';
    }
    return '$formatted записей';
  }

  /// Pre-fills the target amount input when editing an existing goal.
  ///
  /// - `17000000` UZS -> `'17 000 000'`
  /// - `125050` USD -> `'1 250.50'`
  /// - `125000` USD -> `'1 250'`
  static String formatTargetInputSeed(int minorUnits, CurrencyDto currency) {
    switch (currency) {
      case CurrencyDto.uzs:
        return formatNumberOnly(minorUnits, currency);
      case CurrencyDto.usd:
      case CurrencyDto.eur:
      case CurrencyDto.rub:
      case CurrencyDto.byn:
        if (minorUnits % 100 == 0) {
          final isNegative = minorUnits < 0;
          final absMajor = (isNegative ? -minorUnits : minorUnits) ~/ 100;
          return '${isNegative ? '-' : ''}${_groupThousands(absMajor)}';
        }
        return formatNumberOnly(minorUnits, currency);
    }
  }

  static String _groupThousands(int value) {
    final digits = value.toString();
    if (digits.length <= 3) return digits;

    final buffer = StringBuffer();
    final firstGroupLength = digits.length % 3;
    var index = 0;

    if (firstGroupLength > 0) {
      buffer.write(digits.substring(0, firstGroupLength));
      index = firstGroupLength;
    }

    while (index < digits.length) {
      if (buffer.isNotEmpty) {
        buffer.write(' ');
      }
      buffer.write(digits.substring(index, index + 3));
      index += 3;
    }

    return buffer.toString();
  }
}
