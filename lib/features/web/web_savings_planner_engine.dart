import 'dart:collection';

import 'package:nexus_pig/core/platform/platform_int.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/planner/domain/savings_planner_engine.dart';
import 'package:nexus_pig/src/rust/api/planner.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

/// Pure-Dart `BigInt` implementation of `rust/src/engine/planner.rs` for Web.
///
/// Mirrors the Rust engine's Gregorian calendar rules, end-of-month clamping,
/// leap-year arithmetic, exact minor-unit remainder allocation, and ledger
/// evaluation without using floating-point math.
class WebSavingsPlannerEngine implements SavingsPlannerEngine {
  const WebSavingsPlannerEngine();

  static const List<int> _monthEnds = <int>[
    0,
    31,
    59,
    90,
    120,
    151,
    181,
    212,
    243,
    273,
    304,
    334,
    365,
  ];
  static const int _maxYear = 9999;
  static const int _chartInstallments = 64;

  static final BigInt _maxI64 = (BigInt.one << 63) - BigInt.one;
  static final BigInt _minI64 = -(BigInt.one << 63);

  @override
  PlannerRecommendationDto calculatePlan(PlannerInputDto input) {
    final plan = _Plan.create(input);
    final isComplete = plan.remainingMinor == BigInt.zero;
    final hasDates = plan.count > 0;
    final regularMinor =
        plan.quotient +
        (plan.remainder > BigInt.zero ? BigInt.one : BigInt.zero);
    final regularCount = plan.remainder > BigInt.zero
        ? _toCheckedU32(plan.remainder)
        : plan.count;

    return PlannerRecommendationDto(
      remainingMinor: toPlatformInt64(_toCheckedNonNegI64(plan.remainingMinor)),
      contributionCount: plan.count,
      regularMinor: toPlatformInt64(_toCheckedNonNegI64(regularMinor)),
      regularCount: regularCount,
      finalMinor: toPlatformInt64(_toCheckedNonNegI64(plan.quotient)),
      nextDate: hasDates ? plan.schedule.dateAt(plan.skipped).encode() : null,
      nextMinor: toPlatformInt64(_toCheckedNonNegI64(regularMinor)),
      isComplete: isComplete,
      isOverfunded: plan.overfunded,
      isFeasible: isComplete || hasDates,
      isDeadlinePassed: plan.deadline.compareTo(plan.baselineDate) < 0,
      schedule: plan.chart(null),
    );
  }

  @override
  PlannerProgressDto evaluatePlan(PlannerProgressInputDto input) {
    final baseline = input.baseline;
    final plan = _Plan.create(baseline);
    final currentDate = _Date.parse(input.currentDate);
    final currentTarget = BigInt.from(input.currentTargetMinor.toInt());
    final currentSaved = BigInt.from(input.currentSavedMinor.toInt());
    _validateAmounts(currentTarget, currentSaved, baseline.currency);

    final plannedMinor = plan.balanceThrough(currentDate);
    final byDate = SplayTreeMap<_Date, BigInt>();
    var fullBalance = plan.savedMinor;

    for (final tx in input.transactions) {
      final rawDate = _Date.parse(tx.date);
      final date = rawDate.compareTo(plan.baselineDate) >= 0
          ? rawDate
          : plan.baselineDate;
      final delta = BigInt.from(tx.deltaMinor.toInt());
      byDate[date] = (byDate[date] ?? BigInt.zero) + delta;
      fullBalance += delta;
    }

    if (fullBalance != currentSaved) {
      throw const GoalValidationException(
        'planner ledger history does not match its balance',
      );
    }

    var actualMinor = plan.savedMinor;
    final actual = <PlannerPointDto>[_point(plan.baselineDate, actualMinor)];
    for (final entry in byDate.entries) {
      if (entry.key.compareTo(currentDate) > 0) break;
      actualMinor += entry.value;
      _toCheckedI64(actualMinor);
      if (actualMinor < BigInt.zero) {
        throw const GoalValidationException(
          'planner ledger history does not match its balance',
        );
      }
      _dedupPush(actual, _point(entry.key, actualMinor));
    }

    final currentOrdinal = currentDate.ordinal();
    final priorDue = currentOrdinal > 0
        ? plan.balanceThrough(_Date.fromOrdinal(currentOrdinal - 1))
        : plan.savedMinor;

    final PlannerStatusDto status;
    if (actualMinor >= currentTarget) {
      status = PlannerStatusDto.completed;
    } else if (currentDate.compareTo(plan.deadline) > 0) {
      status = PlannerStatusDto.deadlinePassed;
    } else if (actualMinor < priorDue) {
      status = PlannerStatusDto.behind;
    } else if (actualMinor > plannedMinor) {
      status = PlannerStatusDto.ahead;
    } else {
      status = PlannerStatusDto.onTrack;
    }

    return PlannerProgressDto(
      plannedMinor: toPlatformInt64(_toCheckedI64(plannedMinor)),
      actualMinor: toPlatformInt64(_toCheckedI64(actualMinor)),
      differenceMinor: toPlatformInt64(
        _toCheckedI64(actualMinor - plannedMinor),
      ),
      status: status,
      planned: plan.chart(currentDate),
      actual: actual,
    );
  }

  static void _validateAmounts(
    BigInt target,
    BigInt saved,
    CurrencyDto currency,
  ) {
    if (target <= BigInt.zero || target > _maxI64) {
      throw const GoalValidationException(
        'Сумма цели должна быть больше нуля.',
      );
    }
    if (saved < BigInt.zero || saved > _maxI64) {
      throw const GoalValidationException(
        'Накопленная сумма не может быть отрицательной.',
      );
    }
    // Currency parameter kept to match Rust validate_amounts signature.
    switch (currency) {
      case CurrencyDto.uzs:
      case CurrencyDto.usd:
      case CurrencyDto.eur:
      case CurrencyDto.rub:
      case CurrencyDto.byn:
        break;
    }
  }

  static PlannerPointDto _point(_Date date, BigInt amountMinor) =>
      PlannerPointDto(
        date: date.encode(),
        amountMinor: toPlatformInt64(_toCheckedI64(amountMinor)),
      );

  static void _dedupPush(List<PlannerPointDto> list, PlannerPointDto item) {
    if (list.isEmpty || list.last != item) {
      list.add(item);
    }
  }

  static int _toCheckedU32(BigInt value) {
    final maxU32 = (BigInt.one << 32) - BigInt.one;
    if (value < BigInt.zero || value > maxU32) {
      throw const GoalValidationException(
        'arithmetic overflow during plan calculation',
      );
    }
    return value.toInt();
  }

  static int _toCheckedNonNegI64(BigInt value) {
    if (value < BigInt.zero || value > _maxI64) {
      throw const GoalValidationException(
        'arithmetic overflow during plan calculation',
      );
    }
    return value.toInt();
  }

  static int _toCheckedI64(BigInt value) {
    if (value < _minI64 || value > _maxI64) {
      throw const GoalValidationException(
        'arithmetic overflow during plan calculation',
      );
    }
    return value.toInt();
  }

  static int _daysBeforeYear(int year) {
    final previous = year - 1;
    return 365 * previous + previous ~/ 4 - previous ~/ 100 + previous ~/ 400;
  }

  static bool _isLeapYear(int year) =>
      year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);

  static int _daysInMonth(int year, int month) =>
      _monthEnds[month] -
      _monthEnds[month - 1] +
      ((month == 2 && _isLeapYear(year)) ? 1 : 0);
}

class _Date implements Comparable<_Date> {
  const _Date(this.year, this.month, this.day);

  final int year;
  final int month;
  final int day;

  factory _Date.parse(int encoded) {
    if (encoded < 0) {
      throw const GoalValidationException(
        'planner date must be a valid Gregorian YYYYMMDD',
      );
    }
    final year = encoded ~/ 10000;
    final month = (encoded ~/ 100) % 100;
    final day = encoded % 100;
    if (year < 1 ||
        year > WebSavingsPlannerEngine._maxYear ||
        month < 1 ||
        month > 12 ||
        day < 1 ||
        day > WebSavingsPlannerEngine._daysInMonth(year, month)) {
      throw const GoalValidationException(
        'planner date must be a valid Gregorian YYYYMMDD',
      );
    }
    return _Date(year, month, day);
  }

  factory _Date.fromOrdinal(int ordinal) {
    var low = 1;
    var high = WebSavingsPlannerEngine._maxYear;
    while (low < high) {
      final middle = low + ((high - low + 1) ~/ 2);
      if (WebSavingsPlannerEngine._daysBeforeYear(middle) <= ordinal) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }

    var month = 1;
    var day = ordinal - WebSavingsPlannerEngine._daysBeforeYear(low) + 1;
    while (day > WebSavingsPlannerEngine._daysInMonth(low, month)) {
      day -= WebSavingsPlannerEngine._daysInMonth(low, month);
      month += 1;
    }
    return _Date(low, month, day);
  }

  int encode() => year * 10000 + month * 100 + day;

  int ordinal() =>
      WebSavingsPlannerEngine._daysBeforeYear(year) +
      WebSavingsPlannerEngine._monthEnds[month - 1] +
      ((month > 2 && WebSavingsPlannerEngine._isLeapYear(year)) ? 1 : 0) +
      day -
      1;

  int monthIndex() => (year - 1) * 12 + month - 1;

  _Date withMonthOffset(int offset) {
    final index = monthIndex() + offset;
    final targetYear = index ~/ 12 + 1;
    final targetMonth = index % 12 + 1;
    final maxDay = WebSavingsPlannerEngine._daysInMonth(
      targetYear,
      targetMonth,
    );
    return _Date(targetYear, targetMonth, day < maxDay ? day : maxDay);
  }

  @override
  int compareTo(_Date other) {
    if (year != other.year) return year.compareTo(other.year);
    if (month != other.month) return month.compareTo(other.month);
    return day.compareTo(other.day);
  }

  @override
  bool operator ==(Object other) =>
      other is _Date &&
      other.year == year &&
      other.month == month &&
      other.day == day;

  @override
  int get hashCode => Object.hash(year, month, day);
}

class _Schedule {
  const _Schedule(this.anchor, this.frequency);

  final _Date anchor;
  final PlannerFrequencyDto frequency;

  int through(_Date end) {
    if (end.compareTo(anchor) < 0) return 0;
    return switch (frequency) {
      PlannerFrequencyDto.daily => end.ordinal() - anchor.ordinal() + 1,
      PlannerFrequencyDto.weekly => (end.ordinal() - anchor.ordinal()) ~/ 7 + 1,
      PlannerFrequencyDto.monthly => () {
        final offset = end.monthIndex() - anchor.monthIndex();
        return offset + (dateAt(offset).compareTo(end) <= 0 ? 1 : 0);
      }(),
    };
  }

  _Date dateAt(int index) => switch (frequency) {
    PlannerFrequencyDto.daily => _Date.fromOrdinal(anchor.ordinal() + index),
    PlannerFrequencyDto.weekly => _Date.fromOrdinal(
      anchor.ordinal() + 7 * index,
    ),
    PlannerFrequencyDto.monthly => anchor.withMonthOffset(index),
  };
}

class _Plan {
  const _Plan({
    required this.baselineDate,
    required this.deadline,
    required this.schedule,
    required this.skipped,
    required this.count,
    required this.savedMinor,
    required this.remainingMinor,
    required this.quotient,
    required this.remainder,
    required this.overfunded,
  });

  final _Date baselineDate;
  final _Date deadline;
  final _Schedule schedule;
  final int skipped;
  final int count;
  final BigInt savedMinor;
  final BigInt remainingMinor;
  final BigInt quotient;
  final BigInt remainder;
  final bool overfunded;

  factory _Plan.create(PlannerInputDto input) {
    final targetMinor = BigInt.from(input.targetMinor.toInt());
    final savedMinor = BigInt.from(input.savedMinor.toInt());
    WebSavingsPlannerEngine._validateAmounts(
      targetMinor,
      savedMinor,
      input.currency,
    );
    final baselineDate = _Date.parse(input.today);
    final deadline = _Date.parse(input.deadline);
    final schedule = _Schedule(_Date.parse(input.startDate), input.frequency);
    final diff = targetMinor - savedMinor;
    final remainingMinor = diff > BigInt.zero ? diff : BigInt.zero;
    final skipped = baselineDate.compareTo(schedule.anchor) > 0
        ? schedule.through(_Date.fromOrdinal(baselineDate.ordinal() - 1))
        : 0;
    final int count;
    if (remainingMinor == BigInt.zero) {
      count = 0;
    } else {
      final totalThrough = schedule.through(deadline);
      count = totalThrough > skipped ? totalThrough - skipped : 0;
    }
    final BigInt quotient;
    final BigInt remainder;
    if (count == 0) {
      quotient = BigInt.zero;
      remainder = BigInt.zero;
    } else {
      final bigCount = BigInt.from(count);
      quotient = remainingMinor ~/ bigCount;
      remainder = remainingMinor % bigCount;
    }

    return _Plan(
      baselineDate: baselineDate,
      deadline: deadline,
      schedule: schedule,
      skipped: skipped,
      count: count,
      savedMinor: savedMinor,
      remainingMinor: remainingMinor,
      quotient: quotient,
      remainder: remainder,
      overfunded: savedMinor > targetMinor,
    );
  }

  BigInt balanceAfter(int installmentCount) {
    final bigCount = BigInt.from(installmentCount);
    final extra = bigCount < remainder ? bigCount : remainder;
    return savedMinor + quotient * bigCount + extra;
  }

  BigInt balanceThrough(_Date date) {
    final capped = date.compareTo(deadline) <= 0 ? date : deadline;
    final throughCapped = schedule.through(capped);
    final afterSkip = throughCapped > skipped ? throughCapped - skipped : 0;
    final clamped = afterSkip < count ? afterSkip : count;
    return balanceAfter(clamped);
  }

  List<PlannerPointDto> chart(_Date? marker) {
    final points = <PlannerPointDto>[
      WebSavingsPlannerEngine._point(baselineDate, savedMinor),
    ];
    final samples = count < WebSavingsPlannerEngine._chartInstallments
        ? count
        : WebSavingsPlannerEngine._chartInstallments;
    for (var sample = 0; sample < samples; sample++) {
      final index = samples > 1 ? ((count - 1) * sample) ~/ (samples - 1) : 0;
      points.add(
        WebSavingsPlannerEngine._point(
          schedule.dateAt(skipped + index),
          balanceAfter(index + 1),
        ),
      );
    }
    if (baselineDate.compareTo(deadline) <= 0) {
      points.add(WebSavingsPlannerEngine._point(deadline, balanceAfter(count)));
    }
    if (marker != null &&
        marker.compareTo(baselineDate) >= 0 &&
        marker.compareTo(deadline) <= 0) {
      points.add(
        WebSavingsPlannerEngine._point(marker, balanceThrough(marker)),
      );
    }
    points.sort((a, b) => a.date.compareTo(b.date));
    final deduped = <PlannerPointDto>[];
    for (final p in points) {
      WebSavingsPlannerEngine._dedupPush(deduped, p);
    }
    return deduped;
  }
}
