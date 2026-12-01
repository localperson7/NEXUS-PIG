import 'dart:math';

import 'package:nexus_pig/features/future_me/domain/future_me_letter.dart';

import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

final Random _secureRandom = Random.secure();

/// Generates a stable RFC 4122 version 4 UUID using [Random.secure].
String generateGoalId() {
  final bytes = List<int>.generate(16, (_) => _secureRandom.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40; // Version 4
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // Variant 10xx

  final hex = StringBuffer();
  for (var i = 0; i < 16; i++) {
    if (i == 4 || i == 6 || i == 8 || i == 10) {
      hex.write('-');
    }
    hex.write(bytes[i].toRadixString(16).padLeft(2, '0'));
  }
  return hex.toString();
}

/// Converts [CurrencyDto] into its canonical uppercase ISO-4217 database code.
String currencyDtoToDbCode(CurrencyDto currency) {
  switch (currency) {
    case CurrencyDto.uzs:
      return 'UZS';
    case CurrencyDto.usd:
      return 'USD';
    case CurrencyDto.eur:
      return 'EUR';
  }
}

/// Parses an ISO-4217 database code into [CurrencyDto].
CurrencyDto currencyDtoFromDbCode(String code) {
  switch (code) {
    case 'UZS':
      return CurrencyDto.uzs;
    case 'USD':
      return CurrencyDto.usd;
    case 'EUR':
      return CurrencyDto.eur;
    default:
      throw FormatException('Неподдерживаемая валюта в базе данных: "$code".');
  }
}

/// Immutable domain entity representing a local savings goal.
///
/// Monetary fields ([targetMinor], [savedMinor]) are always stored as exact
/// integer minor units (e.g., so'm for UZS, cents for USD/EUR).
///
/// [imagePath] stores an app-managed image reference (e.g., `<uuid>.jpg`)
/// resolved through `GoalImageStore`, ensuring portability across OS container
/// path relocations.
class SavingsGoal {
  SavingsGoal({
    required this.id,
    required this.name,
    required this.targetMinor,
    this.savedMinor = 0,
    required this.currency,
    DateTime? deadline,
    this.imagePath,
    this.futureMe,
    required this.isFeatured,
    required DateTime createdAt,
    required DateTime updatedAt,
  }) : assert(id.isNotEmpty, 'Goal id must not be empty'),
       assert(targetMinor > 0, 'Goal targetMinor must be > 0'),
       assert(savedMinor >= 0, 'Goal savedMinor must be >= 0'),
       deadline = deadline == null ? null : normalizeDateOnly(deadline),
       createdAt = DateTime.fromMillisecondsSinceEpoch(
         createdAt.millisecondsSinceEpoch,
         isUtc: true,
       ),
       updatedAt = DateTime.fromMillisecondsSinceEpoch(
         updatedAt.millisecondsSinceEpoch,
         isUtc: true,
       );

  /// Stable unique identifier (UUID v4).
  final String id;

  /// Validated, normalized user-facing goal title.
  final String name;

  /// Target amount in integer minor units (`> 0`).
  final int targetMinor;

  /// Saved amount in integer minor units (`>= 0`, always `0` for new goals).
  final int savedMinor;

  /// Goal currency (`UZS`, `USD`, or `EUR`).
  final CurrencyDto currency;

  /// Optional target date normalized to date-only UTC (`YYYY-MM-DD`).
  final DateTime? deadline;

  /// Optional app-managed image reference resolved via `GoalImageStore`.
  final String? imagePath;

  final FutureMeStatus? futureMe;

  /// Authoritative integer completion status in the goal's accounting currency.
  ///
  /// Exactly 100% (`savedMinor == targetMinor`) and overfunded
  /// (`savedMinor > targetMinor`) are completed; anything strictly below
  /// `targetMinor` (including 99.99%) remains active.
  bool get isCompleted => savedMinor >= targetMinor;

  /// Whether the goal is still unfinished (`savedMinor < targetMinor`).
  bool get isActive => !isCompleted;

  bool get canOpenFutureMe =>
      futureMe != null && (isCompleted || futureMe!.revealedAt != null);

  /// Whether this goal is currently featured on the Home screen.
  final bool isFeatured;

  /// Creation timestamp.
  final DateTime createdAt;

  /// Last modification timestamp.
  final DateTime updatedAt;

  /// Generates a stable RFC 4122 version 4 UUID using [Random.secure].
  static String generateId() => generateGoalId();

  /// Normalizes any [DateTime] to a date-only UTC instance (`YYYY-MM-DD 00:00:00Z`).
  static DateTime normalizeDateOnly(DateTime date) {
    return DateTime.utc(date.year, date.month, date.day);
  }

  /// Formats [date] as an ISO-8601 calendar date (`YYYY-MM-DD`), or `null`.
  static String? formatDeadlineIso(DateTime? date) {
    if (date == null) return null;
    final normalized = normalizeDateOnly(date);
    final year = normalized.year.toString().padLeft(4, '0');
    final month = normalized.month.toString().padLeft(2, '0');
    final day = normalized.day.toString().padLeft(2, '0');
    return '$year-$month-$day';
  }

  /// Parses an ISO-8601 calendar date (`YYYY-MM-DD`) into date-only UTC.
  static DateTime? parseDeadlineIso(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final parts = raw.trim().split('-');
    if (parts.length != 3) {
      throw FormatException('Некорректный формат даты дедлайна: "$raw".');
    }
    final year = int.parse(parts[0]);
    final month = int.parse(parts[1]);
    final day = int.parse(parts[2]);
    return DateTime.utc(year, month, day);
  }

  /// Returns a copy with selectively updated fields.
  ///
  /// Pass [clearDeadline] or [clearImagePath] as `true` to explicitly clear
  /// those nullable fields.
  SavingsGoal copyWith({
    String? id,
    String? name,
    int? targetMinor,
    int? savedMinor,
    CurrencyDto? currency,
    DateTime? deadline,
    bool clearDeadline = false,
    String? imagePath,
    bool clearImagePath = false,
    bool? isFeatured,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return SavingsGoal(
      id: id ?? this.id,
      name: name ?? this.name,
      targetMinor: targetMinor ?? this.targetMinor,
      savedMinor: savedMinor ?? this.savedMinor,
      currency: currency ?? this.currency,
      deadline: clearDeadline ? null : (deadline ?? this.deadline),
      imagePath: clearImagePath ? null : (imagePath ?? this.imagePath),
      futureMe: futureMe,
      isFeatured: isFeatured ?? this.isFeatured,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SavingsGoal &&
            runtimeType == other.runtimeType &&
            id == other.id &&
            name == other.name &&
            targetMinor == other.targetMinor &&
            savedMinor == other.savedMinor &&
            currency == other.currency &&
            deadline == other.deadline &&
            imagePath == other.imagePath &&
            futureMe == other.futureMe &&
            isFeatured == other.isFeatured &&
            createdAt == other.createdAt &&
            updatedAt == other.updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    targetMinor,
    savedMinor,
    currency,
    deadline,
    imagePath,
    futureMe,
    isFeatured,
    createdAt,
    updatedAt,
  );

  @override
  String toString() {
    return 'SavingsGoal('
        'id: $id, '
        'name: $name, '
        'targetMinor: $targetMinor, '
        'savedMinor: $savedMinor, '
        'currency: $currency, '
        'deadline: ${formatDeadlineIso(deadline)}, '
        'imagePath: $imagePath, '
        'isFeatured: $isFeatured'
        ')';
  }
}
