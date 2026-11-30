import 'package:flutter/services.dart';

/// Strict `ДД.ММ.ГГГГ` parsing for manually typed goal deadlines.
///
/// Only the exact two-digit day, two-digit month and four-digit year form is
/// accepted. Values are never corrected: `31.02.2027` is rejected rather than
/// rolled over to March.
abstract final class DeadlineInput {
  static final RegExp _pattern = RegExp(r'^(\d{2})\.(\d{2})\.(\d{4})$');

  /// Formats a calendar date as `ДД.ММ.ГГГГ`.
  static String format(DateTime date) =>
      '${_two(date.day)}.${_two(date.month)}.${date.year.toString().padLeft(4, '0')}';

  /// Returns the UTC date-only value for a valid Gregorian date, otherwise null.
  static DateTime? tryParse(String raw) {
    final match = _pattern.firstMatch(raw.trim());
    if (match == null) return null;
    final day = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final year = int.parse(match.group(3)!);
    if (year < 1 || month < 1 || month > 12 || day < 1) return null;
    if (day > daysInMonth(year, month)) return null;
    return DateTime.utc(year, month, day);
  }

  /// Gregorian month length, including the 100/400-year leap rules.
  static int daysInMonth(int year, int month) => switch (month) {
    2 => _isLeapYear(year) ? 29 : 28,
    4 || 6 || 9 || 11 => 30,
    _ => 31,
  };

  static bool _isLeapYear(int year) =>
      year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);

  static String _two(int value) => value.toString().padLeft(2, '0');
}

/// Keeps manual date entry to digits and dots, at most `ДД.ММ.ГГГГ` long.
///
/// When a digit is appended to exactly `ДД` or `ДД.ММ`, the next separator is
/// added so a user can type `17072027`; typing that separator again is
/// ignored. Text the user typed is never rewritten,
/// so incomplete forms such as `1.7.27` stay visible and are rejected.
class DeadlineInputFormatter extends TextInputFormatter {
  const DeadlineInputFormatter();

  static final RegExp _allowed = RegExp(r'^[0-9.]*$');
  static final RegExp _needsSeparator = RegExp(r'^(\d{2}|\d{2}\.\d{2})$');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = newValue.text;
    if (!_allowed.hasMatch(text) || text.length > 10) return oldValue;
    // A separator typed right after the one added automatically is a no-op.
    if (text == '${oldValue.text}.' && oldValue.text.endsWith('.')) {
      return oldValue;
    }
    final appendedDigit =
        text.length == oldValue.text.length + 1 &&
        text.startsWith(oldValue.text) &&
        newValue.selection.baseOffset == text.length &&
        RegExp(r'\d$').hasMatch(text);
    if (appendedDigit && _needsSeparator.hasMatch(text)) {
      final withSeparator = '$text.';
      return TextEditingValue(
        text: withSeparator,
        selection: TextSelection.collapsed(offset: withSeparator.length),
      );
    }
    return newValue;
  }
}
