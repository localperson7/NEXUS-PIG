import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:nexus_pig/core/platform/platform_int.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

/// Pure-Dart `BigInt` implementation of [SavingsCalculationEngine] for the
/// iPhone / Web PWA where native Rust FFI is unavailable.
///
/// Mirrors `rust/src/engine/*` without any floating-point arithmetic on
/// monetary balances, exchange rates, or progress percentages.
class WebSavingsEngine implements SavingsCalculationEngine {
  const WebSavingsEngine();

  static const int maxSavedMinor = 900000000000000;
  static const int maxGoalNameChars = 48;
  static const int maxTransactionNoteChars = 120;
  static const int maxRateDecimals = 12;

  @override
  String engineVersion() => '0.1.0-web-bigint';

  @override
  GoalProgressDto demoFeaturedGoalProgress() => computeGoalProgress(
    savedMinor: 11050000,
    targetMinor: 17000000,
    currency: CurrencyDto.uzs,
  );

  @override
  CurrencyMetadataDto currencyMetadata(CurrencyDto currency) {
    return CurrencyMetadataDto(
      currency: currency,
      code: _code(currency),
      decimalPlaces: _decimalPlaces(currency),
      symbol: switch (currency) {
        CurrencyDto.uzs => "so'm",
        CurrencyDto.usd => r'$',
        CurrencyDto.eur => '€',
        CurrencyDto.rub => '₽',
        CurrencyDto.byn => 'Br',
      },
    );
  }

  @override
  GoalProgressDto computeGoalProgress({
    required int savedMinor,
    required int targetMinor,
    required CurrencyDto currency,
  }) {
    if (savedMinor < 0) {
      throw const GoalValidationException(
        'Накопленная сумма не может быть отрицательной',
      );
    }
    if (targetMinor <= 0) {
      throw const GoalValidationException(
        'Целевая сумма должна быть больше нуля',
      );
    }

    final savedBig = BigInt.from(savedMinor);
    final targetBig = BigInt.from(targetMinor);
    final rawBps = _roundHalfUp(savedBig * BigInt.from(10000), targetBig);
    final clampedBps = rawBps > BigInt.from(10000) ? 10000 : rawBps.toInt();
    final remainingMinor = savedMinor >= targetMinor
        ? 0
        : targetMinor - savedMinor;
    final overfundedMinor = savedMinor > targetMinor
        ? savedMinor - targetMinor
        : 0;

    return GoalProgressDto(
      currency: currency,
      savedMinor: toPlatformInt64(savedMinor),
      targetMinor: toPlatformInt64(targetMinor),
      remainingMinor: toPlatformInt64(remainingMinor),
      overfundedMinor: toPlatformInt64(overfundedMinor),
      clampedProgressBps: clampedBps,
      rawProgressBps: rawBps,
      isCompleted: savedMinor >= targetMinor,
      isOverfunded: savedMinor > targetMinor,
    );
  }

  @override
  PortfolioSummaryDto computePortfolioSummary({
    required List<GoalInputDto> goals,
    required CurrencyDto currency,
  }) {
    var totalSaved = BigInt.zero;
    var totalTarget = BigInt.zero;

    for (final g in goals) {
      if (g.currency != currency) {
        throw const GoalValidationException(
          'Валюта одной из целей не совпадает с валютой сводки',
        );
      }
      final gs = g.savedMinor.toInt();
      final gt = g.targetMinor.toInt();
      if (gs < 0 || gt <= 0) {
        throw const GoalValidationException('Некорректные параметры цели');
      }
      totalSaved += BigInt.from(gs);
      totalTarget += BigInt.from(gt);
    }

    final totalSavedInt = _toCheckedInt(totalSaved);
    final totalTargetInt = _toCheckedInt(totalTarget);
    final remainingMinor = totalSaved >= totalTarget
        ? 0
        : _toCheckedInt(totalTarget - totalSaved);
    final overfundedMinor = totalSaved > totalTarget
        ? _toCheckedInt(totalSaved - totalTarget)
        : 0;
    final rawBps = totalTarget == BigInt.zero
        ? BigInt.zero
        : _roundHalfUp(totalSaved * BigInt.from(10000), totalTarget);
    final clampedBps = rawBps > BigInt.from(10000) ? 10000 : rawBps.toInt();

    return PortfolioSummaryDto(
      currency: currency,
      goalCount: goals.length,
      totalSavedMinor: toPlatformInt64(totalSavedInt),
      totalTargetMinor: toPlatformInt64(totalTargetInt),
      totalRemainingMinor: toPlatformInt64(remainingMinor),
      totalOverfundedMinor: toPlatformInt64(overfundedMinor),
      clampedProgressBps: clampedBps,
      rawProgressBps: rawBps,
    );
  }

  @override
  String validateGoalName(String rawName) {
    final normalized = rawName
        .trim()
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty)
        .join(' ');
    if (normalized.isEmpty) {
      throw const GoalValidationException('Введите название цели');
    }
    if (_hasControlChars(normalized)) {
      throw const GoalValidationException(
        'Название цели содержит недопустимые символы',
      );
    }
    if (normalized.characters.length > maxGoalNameChars) {
      throw const GoalValidationException(
        'Название цели слишком длинное: максимум $maxGoalNameChars символов',
      );
    }
    return normalized;
  }

  @override
  int parseTargetAmount(String rawAmount, CurrencyDto currency) {
    final cleaned = rawAmount.replaceAll(RegExp(r'[\s\u00A0\u202F_]'), '');
    if (cleaned.isEmpty) {
      throw const GoalValidationException('Введите сумму');
    }
    if (cleaned.startsWith('-')) {
      throw const GoalValidationException('Сумма должна быть больше нуля');
    }

    final decimals = _decimalPlaces(currency);
    final sepIndex = _findDecimalSeparator(cleaned);
    final String intPart;
    final String fracPart;

    if (sepIndex == -1) {
      intPart = cleaned;
      fracPart = '';
    } else {
      intPart = cleaned.substring(0, sepIndex);
      fracPart = cleaned.substring(sepIndex + 1);
      if (decimals == 0) {
        throw const GoalValidationException(
          'Для UZS укажите целую сумму без копеек',
        );
      }
      if (fracPart.isEmpty || fracPart.length > decimals) {
        throw const GoalValidationException(
          'Укажите не более 2 знаков после запятой',
        );
      }
    }

    if (intPart.isEmpty && fracPart.isEmpty) {
      throw const GoalValidationException('Некорректный формат суммы');
    }
    if (!_digitsOnly(intPart) || !_digitsOnly(fracPart)) {
      throw const GoalValidationException('Некорректный формат суммы');
    }

    final paddedFrac = fracPart.padRight(decimals, '0');
    final combined = '${intPart.isEmpty ? '0' : intPart}$paddedFrac';
    final parsed = BigInt.tryParse(combined);
    if (parsed == null) {
      throw const GoalValidationException('Некорректный формат суммы');
    }
    if (parsed <= BigInt.zero) {
      throw const GoalValidationException('Сумма должна быть больше нуля');
    }
    if (parsed > BigInt.from(maxSavedMinor)) {
      throw const GoalValidationException('Сумма превышает допустимый лимит');
    }
    return parsed.toInt();
  }

  @override
  NewGoalValidationDto validateAndPreviewNewGoal({
    required String rawName,
    required String rawTargetAmount,
    required CurrencyDto currency,
  }) {
    final name = validateGoalName(rawName);
    final targetMinor = parseTargetAmount(rawTargetAmount, currency);
    final progress = computeGoalProgress(
      savedMinor: 0,
      targetMinor: targetMinor,
      currency: currency,
    );
    return NewGoalValidationDto(
      normalizedName: name,
      targetMinor: toPlatformInt64(targetMinor),
      currency: currency,
      initialProgress: progress,
    );
  }

  @override
  ValidatedTransactionDto validateTransaction({
    required String rawAmount,
    required TransactionKindDto kind,
    required CurrencyDto goalCurrency,
    required CurrencyDto requestedCurrency,
    required int currentSavedMinor,
    required int targetMinor,
    String? rawNote,
  }) {
    if (requestedCurrency != goalCurrency) {
      throw GoalValidationException(
        'Валюта операции не совпадает с валютой цели (${_code(goalCurrency)})',
      );
    }
    if (currentSavedMinor < 0) {
      throw const GoalValidationException(
        'Накопленная сумма не может быть отрицательной',
      );
    }
    if (targetMinor <= 0) {
      throw const GoalValidationException(
        'Целевая сумма должна быть больше нуля',
      );
    }
    final amountMinor = parseTargetAmount(rawAmount, goalCurrency);
    final note = _validateNote(rawNote);

    final int nextSaved;
    if (kind == TransactionKindDto.deposit) {
      final sum = BigInt.from(currentSavedMinor) + BigInt.from(amountMinor);
      if (sum > BigInt.from(maxSavedMinor)) {
        throw const GoalValidationException(
          'Итоговый баланс превышает допустимый лимит',
        );
      }
      nextSaved = sum.toInt();
    } else {
      if (amountMinor > currentSavedMinor) {
        throw const GoalValidationException(
          'Нельзя забрать больше накопленного',
        );
      }
      nextSaved = currentSavedMinor - amountMinor;
    }

    final progress = computeGoalProgress(
      savedMinor: nextSaved,
      targetMinor: targetMinor,
      currency: goalCurrency,
    );

    return ValidatedTransactionDto(
      kind: kind,
      amountMinor: toPlatformInt64(amountMinor),
      currency: goalCurrency,
      normalizedNote: note,
      resultingSavedMinor: toPlatformInt64(nextSaved),
      resultingProgress: progress,
    );
  }

  @override
  GoalProgressDto replayGoalLedger({
    required String goalId,
    required int targetMinor,
    required CurrencyDto goalCurrency,
    required List<LedgerEntryDto> entries,
  }) {
    if (targetMinor <= 0) {
      throw const GoalValidationException(
        'Целевая сумма должна быть больше нуля',
      );
    }
    var balance = BigInt.zero;
    final reversedIds = <String>{};

    for (final entry in entries) {
      final entryAmt = entry.amountMinor.toInt();
      if (entry.id.trim().isEmpty || entryAmt <= 0) {
        throw const GoalValidationException(
          'Некорректная запись в журнале операций',
        );
      }
      if (entry.goalId != goalId) {
        throw const GoalValidationException(
          'Операция не принадлежит выбранной цели',
        );
      }
      if (entry.currency != goalCurrency) {
        throw GoalValidationException(
          'Валюта операции не совпадает с валютой цели (${_code(goalCurrency)})',
        );
      }
      final revId = entry.reversedTransactionId;
      if (revId != null) {
        if (revId.trim().isEmpty) {
          throw const GoalValidationException(
            'Некорректная запись в журнале операций',
          );
        }
        if (!reversedIds.add(revId)) {
          throw const GoalValidationException('Эта операция уже была отменена');
        }
      }
      if (entry.kind == TransactionKindDto.deposit) {
        balance += BigInt.from(entryAmt);
        if (balance > BigInt.from(maxSavedMinor)) {
          throw const GoalValidationException(
            'Итоговый баланс превышает допустимый лимит',
          );
        }
      } else {
        final amt = BigInt.from(entryAmt);
        if (amt > balance) {
          throw const GoalValidationException(
            'Нельзя забрать больше накопленного',
          );
        }
        balance -= amt;
      }
    }

    return computeGoalProgress(
      savedMinor: balance.toInt(),
      targetMinor: targetMinor,
      currency: goalCurrency,
    );
  }

  @override
  ReversalPlanDto planTransactionReversal({
    required String goalId,
    required int targetMinor,
    required CurrencyDto goalCurrency,
    required List<LedgerEntryDto> entries,
    required String targetTransactionId,
  }) {
    final current = replayGoalLedger(
      goalId: goalId,
      targetMinor: targetMinor,
      goalCurrency: goalCurrency,
      entries: entries,
    );

    LedgerEntryDto? target;
    for (final entry in entries) {
      if (entry.id == targetTransactionId) {
        target = entry;
        break;
      }
    }
    if (target == null) {
      throw const GoalValidationException('Операция для отмены не найдена');
    }
    if (target.reversedTransactionId != null) {
      throw const GoalValidationException(
        'Корректирующую запись нельзя отменить повторно',
      );
    }
    if (entries.any((e) => e.reversedTransactionId == targetTransactionId)) {
      throw const GoalValidationException('Эта операция уже была отменена');
    }

    final reversalKind = target.kind == TransactionKindDto.deposit
        ? TransactionKindDto.withdrawal
        : TransactionKindDto.deposit;

    final targetAmt = target.amountMinor.toInt();
    final currentSaved = current.savedMinor.toInt();
    final int resultingSaved;
    if (reversalKind == TransactionKindDto.withdrawal) {
      if (targetAmt > currentSaved) {
        throw const GoalValidationException(
          'Нельзя забрать больше накопленного',
        );
      }
      resultingSaved = currentSaved - targetAmt;
    } else {
      final sum = BigInt.from(currentSaved) + BigInt.from(targetAmt);
      if (sum > BigInt.from(maxSavedMinor)) {
        throw const GoalValidationException(
          'Итоговый баланс превышает допустимый лимит',
        );
      }
      resultingSaved = sum.toInt();
    }

    final resultingProgress = computeGoalProgress(
      savedMinor: resultingSaved,
      targetMinor: targetMinor,
      currency: goalCurrency,
    );

    return ReversalPlanDto(
      reversalKind: reversalKind,
      amountMinor: toPlatformInt64(targetAmt),
      currency: goalCurrency,
      targetTransactionId: target.id,
      resultingSavedMinor: toPlatformInt64(resultingSaved),
      resultingProgress: resultingProgress,
    );
  }

  @override
  List<RatePairDto> buildCbuRatePairs({
    required String usdToUzs,
    required String eurToUzs,
  }) {
    final usd = _parseRate(usdToUzs);
    final eur = _parseRate(eurToUzs);

    final pairs = <(CurrencyDto, CurrencyDto, BigInt, BigInt)>[
      (CurrencyDto.usd, CurrencyDto.uzs, usd.$1, usd.$2),
      (CurrencyDto.uzs, CurrencyDto.usd, usd.$2, usd.$1),
      (CurrencyDto.eur, CurrencyDto.uzs, eur.$1, eur.$2),
      (CurrencyDto.uzs, CurrencyDto.eur, eur.$2, eur.$1),
      (CurrencyDto.eur, CurrencyDto.usd, eur.$1 * usd.$2, eur.$2 * usd.$1),
      (CurrencyDto.usd, CurrencyDto.eur, usd.$1 * eur.$2, usd.$2 * eur.$1),
    ];

    return [
      for (final (from, to, num, den) in pairs) _ratePair(from, to, num, den),
    ];
  }

  @override
  RatePairDto buildCbuQuotedRatePair({
    required CurrencyDto source,
    required CurrencyDto target,
    required String sourceRate,
    required int sourceNominal,
    required String targetRate,
    required int targetNominal,
  }) {
    if (sourceNominal < 1 || targetNominal < 1) {
      throw const GoalValidationException('Курс валют должен быть больше нуля');
    }
    final (fromNum, fromDen) = _parseRate(sourceRate);
    final (toNum, toDen) = _parseRate(targetRate);
    return _ratePair(
      source,
      target,
      fromNum * toDen * BigInt.from(targetNominal),
      fromDen * toNum * BigInt.from(sourceNominal),
    );
  }

  static RatePairDto _ratePair(
    CurrencyDto source,
    CurrencyDto target,
    BigInt numerator,
    BigInt denominator,
  ) {
    final (num, den) = _reduce(numerator, denominator);
    final checkedNum = _toCheckedInt(num);
    final checkedDen = _toCheckedInt(den);
    if (BigInt.from(checkedNum) != num || BigInt.from(checkedDen) != den) {
      throw const GoalValidationException(
        'Курс валют превышает допустимый диапазон',
      );
    }
    return RatePairDto(
      sourceCurrency: source,
      targetCurrency: target,
      rateNumerator: toPlatformInt64(checkedNum),
      rateDenominator: toPlatformInt64(checkedDen),
      rateDisplay: _formatRateDisplay(source, target, num, den),
    );
  }

  @override
  int convertMinorAmount({
    required int amountMinor,
    required CurrencyDto sourceCurrency,
    required CurrencyDto targetCurrency,
    required int rateNumerator,
    required int rateDenominator,
  }) => convertMinorUnits(
    amountMinor: amountMinor,
    sourceCurrency: sourceCurrency,
    targetCurrency: targetCurrency,
    rateNumerator: rateNumerator,
    rateDenominator: rateDenominator,
  );

  int convertMinorUnits({
    required int amountMinor,
    required CurrencyDto sourceCurrency,
    required CurrencyDto targetCurrency,
    required int rateNumerator,
    required int rateDenominator,
  }) {
    if (amountMinor < 0) {
      throw const GoalValidationException('Сумма не может быть отрицательной');
    }
    if (rateNumerator <= 0 || rateDenominator <= 0) {
      throw const GoalValidationException('Курс валют должен быть больше нуля');
    }
    if (sourceCurrency == targetCurrency) {
      if (rateNumerator != rateDenominator) {
        throw const GoalValidationException(
          'Валюта курса не соответствует выбранной операции',
        );
      }
      return amountMinor;
    }
    if (amountMinor == 0) return 0;

    final powS = BigInt.from(10).pow(_decimalPlaces(sourceCurrency));
    final powT = BigInt.from(10).pow(_decimalPlaces(targetCurrency));
    final num = BigInt.from(amountMinor) * BigInt.from(rateNumerator) * powT;
    final den = BigInt.from(rateDenominator) * powS;
    final converted = _roundHalfUp(num, den);
    return _toCheckedInt(converted);
  }

  @override
  ConvertedGoalDisplayDto convertGoalDisplay({
    required int savedMinor,
    required int targetMinor,
    required int remainingMinor,
    required int overfundedMinor,
    required CurrencyDto goalCurrency,
    required CurrencyDto displayCurrency,
    required int rateNumerator,
    required int rateDenominator,
  }) {
    final convSaved = convertMinorUnits(
      amountMinor: savedMinor,
      sourceCurrency: goalCurrency,
      targetCurrency: displayCurrency,
      rateNumerator: rateNumerator,
      rateDenominator: rateDenominator,
    );
    final convTarget = convertMinorUnits(
      amountMinor: targetMinor,
      sourceCurrency: goalCurrency,
      targetCurrency: displayCurrency,
      rateNumerator: rateNumerator,
      rateDenominator: rateDenominator,
    );
    final convRemaining = convertMinorUnits(
      amountMinor: remainingMinor,
      sourceCurrency: goalCurrency,
      targetCurrency: displayCurrency,
      rateNumerator: rateNumerator,
      rateDenominator: rateDenominator,
    );
    final convOverfunded = convertMinorUnits(
      amountMinor: overfundedMinor,
      sourceCurrency: goalCurrency,
      targetCurrency: displayCurrency,
      rateNumerator: rateNumerator,
      rateDenominator: rateDenominator,
    );
    final reduced = _reduce(
      BigInt.from(rateNumerator),
      BigInt.from(rateDenominator),
    );
    return ConvertedGoalDisplayDto(
      displayCurrency: displayCurrency,
      savedMinor: toPlatformInt64(convSaved),
      targetMinor: toPlatformInt64(convTarget),
      remainingMinor: toPlatformInt64(convRemaining),
      overfundedMinor: toPlatformInt64(convOverfunded),
      rateDisplay: _formatRateDisplay(
        goalCurrency,
        displayCurrency,
        reduced.$1,
        reduced.$2,
      ),
    );
  }

  @override
  ValidatedCrossCurrencyDepositDto validateCrossCurrencyDeposit({
    required String rawAmount,
    required CurrencyDto originalCurrency,
    required CurrencyDto goalCurrency,
    required int currentSavedMinor,
    required int targetMinor,
    required int rateNumerator,
    required int rateDenominator,
    String? rawNote,
  }) {
    final tx = validateCrossCurrencyTransaction(
      kind: TransactionKindDto.deposit,
      rawAmount: rawAmount,
      originalCurrency: originalCurrency,
      goalCurrency: goalCurrency,
      currentSavedMinor: currentSavedMinor,
      targetMinor: targetMinor,
      rateNumerator: rateNumerator,
      rateDenominator: rateDenominator,
      rawNote: rawNote,
    );
    return ValidatedCrossCurrencyDepositDto(
      originalAmountMinor: tx.originalAmountMinor,
      originalCurrency: tx.originalCurrency,
      convertedAmountMinor: tx.convertedAmountMinor,
      goalCurrency: tx.goalCurrency,
      rateNumerator: tx.rateNumerator,
      rateDenominator: tx.rateDenominator,
      rateDisplay: tx.rateDisplay,
      normalizedNote: tx.normalizedNote,
      resultingSavedMinor: tx.resultingSavedMinor,
      resultingProgress: tx.resultingProgress,
    );
  }

  @override
  ValidatedCrossCurrencyTransactionDto validateCrossCurrencyTransaction({
    required TransactionKindDto kind,
    required String rawAmount,
    required CurrencyDto originalCurrency,
    required CurrencyDto goalCurrency,
    required int currentSavedMinor,
    required int targetMinor,
    required int rateNumerator,
    required int rateDenominator,
    String? rawNote,
  }) {
    if (currentSavedMinor < 0 || targetMinor <= 0) {
      throw const GoalValidationException('Некорректные параметры цели');
    }
    final originalMinor = parseTargetAmount(rawAmount, originalCurrency);
    final note = _validateNote(rawNote);
    final convertedMinor = convertMinorUnits(
      amountMinor: originalMinor,
      sourceCurrency: originalCurrency,
      targetCurrency: goalCurrency,
      rateNumerator: rateNumerator,
      rateDenominator: rateDenominator,
    );
    if (convertedMinor <= 0) {
      throw const GoalValidationException(
        'Сумма после конвертации меньше минимальной единицы валюты цели',
      );
    }

    final int nextSaved;
    if (kind == TransactionKindDto.deposit) {
      final sum = BigInt.from(currentSavedMinor) + BigInt.from(convertedMinor);
      if (sum > BigInt.from(maxSavedMinor)) {
        throw const GoalValidationException(
          'Итоговый баланс превышает допустимый лимит',
        );
      }
      nextSaved = sum.toInt();
    } else {
      if (convertedMinor > currentSavedMinor) {
        throw const GoalValidationException(
          'Нельзя забрать больше накопленного',
        );
      }
      nextSaved = currentSavedMinor - convertedMinor;
    }

    final progress = computeGoalProgress(
      savedMinor: nextSaved,
      targetMinor: targetMinor,
      currency: goalCurrency,
    );

    final reduced = _reduce(
      BigInt.from(rateNumerator),
      BigInt.from(rateDenominator),
    );
    return ValidatedCrossCurrencyTransactionDto(
      kind: kind,
      originalAmountMinor: toPlatformInt64(originalMinor),
      originalCurrency: originalCurrency,
      convertedAmountMinor: toPlatformInt64(convertedMinor),
      goalCurrency: goalCurrency,
      rateNumerator: toPlatformInt64(_toCheckedInt(reduced.$1)),
      rateDenominator: toPlatformInt64(_toCheckedInt(reduced.$2)),
      rateDisplay: _formatRateDisplay(
        originalCurrency,
        goalCurrency,
        reduced.$1,
        reduced.$2,
      ),
      normalizedNote: note,
      resultingSavedMinor: toPlatformInt64(nextSaved),
      resultingProgress: progress,
    );
  }

  static BigInt _roundHalfUp(BigInt num, BigInt den) {
    return (num * BigInt.two + den) ~/ (den * BigInt.two);
  }

  static (BigInt, BigInt) _reduce(BigInt num, BigInt den) {
    final g = num.gcd(den);
    return (num ~/ g, den ~/ g);
  }

  static int _toCheckedInt(BigInt value) {
    final maxI64 = (BigInt.one << 63) - BigInt.one;
    if (value < BigInt.zero || value > maxI64) {
      throw const GoalValidationException('Переполнение при вычислении');
    }
    return value.toInt();
  }

  static int _decimalPlaces(CurrencyDto currency) =>
      currency == CurrencyDto.uzs ? 0 : 2;

  static String _code(CurrencyDto currency) => currency.name.toUpperCase();

  static bool _hasControlChars(String s) {
    for (final rune in s.runes) {
      if (rune < 0x20 || (rune >= 0x7F && rune <= 0x9F)) {
        return true;
      }
    }
    return false;
  }

  static String? _validateNote(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (_hasControlChars(trimmed)) {
      throw const GoalValidationException(
        'Заметка содержит недопустимые управляющие символы',
      );
    }
    if (trimmed.characters.length > maxTransactionNoteChars) {
      throw GoalValidationException(
        'Заметка слишком длинная: ${trimmed.characters.length} из $maxTransactionNoteChars символов',
      );
    }
    return trimmed;
  }

  static int _findDecimalSeparator(String s) {
    var idx = -1;
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c == 46 || c == 44) {
        if (idx != -1) {
          throw const GoalValidationException('Некорректный формат суммы');
        }
        idx = i;
      }
    }
    return idx;
  }

  static bool _digitsOnly(String s) {
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c < 48 || c > 57) return false;
    }
    return true;
  }

  static (BigInt, BigInt) _parseRate(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.startsWith('-')) {
      throw const GoalValidationException('Некорректный курс валют');
    }
    final sep = _findDecimalSeparator(trimmed);
    final intPart = sep == -1 ? trimmed : trimmed.substring(0, sep);
    final fracPart = sep == -1 ? '' : trimmed.substring(sep + 1);
    if (sep != -1 && (fracPart.isEmpty || fracPart.length > maxRateDecimals)) {
      throw const GoalValidationException('Некорректный курс валют');
    }
    if (!_digitsOnly(intPart) || !_digitsOnly(fracPart)) {
      throw const GoalValidationException('Некорректный курс валют');
    }
    final num = BigInt.parse('${intPart.isEmpty ? '0' : intPart}$fracPart');
    if (num <= BigInt.zero) {
      throw const GoalValidationException('Курс валют должен быть больше нуля');
    }
    final den = BigInt.from(10).pow(fracPart.length);
    return _reduce(num, den);
  }

  static String _formatGrouped(BigInt value) {
    final s = value.toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(' ');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  static String _formatRationalFixed(BigInt num, BigInt den, int decimals) {
    final scale = BigInt.from(10).pow(decimals);
    final rounded = _roundHalfUp(num * scale, den);
    final whole = rounded ~/ scale;
    final frac = (rounded % scale).toString().padLeft(decimals, '0');
    return decimals == 0
        ? _formatGrouped(whole)
        : '${_formatGrouped(whole)}.$frac';
  }

  static String _formatRateDisplay(
    CurrencyDto source,
    CurrencyDto target,
    BigInt num,
    BigInt den,
  ) {
    if (source == target) {
      return '1 ${_code(source)} = 1 ${_code(target)}';
    }
    if (target == CurrencyDto.uzs) {
      return '1 ${_code(source)} = ${_formatRationalFixed(num, den, 2)} UZS';
    }
    if (source == CurrencyDto.uzs) {
      return '1 ${_code(target)} = ${_formatRationalFixed(den, num, 2)} UZS';
    }
    return '1 ${_code(source)} = ${_formatRationalFixed(num, den, 4)} ${_code(target)}';
  }
}
