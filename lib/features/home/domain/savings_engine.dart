import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show AnyhowException, PanicException;
import 'package:nexus_pig/core/platform/platform_int.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' as rust_api;
import 'package:nexus_pig/src/rust/api/savings.dart'
    show
        ConvertedGoalDisplayDto,
        CurrencyDto,
        CurrencyMetadataDto,
        GoalInputDto,
        GoalProgressDto,
        LedgerEntryDto,
        NewGoalValidationDto,
        PortfolioSummaryDto,
        RatePairDto,
        ReversalPlanDto,
        TransactionKindDto,
        ValidatedCrossCurrencyDepositDto,
        ValidatedCrossCurrencyTransactionDto,
        ValidatedTransactionDto;

/// Typed validation or domain error produced by the savings calculation engine.
///
/// Always carries a clean, user-facing message without FFI wrapper prefixes or
/// native stack traces.
class GoalValidationException implements Exception {
  const GoalValidationException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Abstraction over the NEXUS PIG calculation & validation engine
/// (implemented by Rust FFI).
abstract class SavingsCalculationEngine {
  GoalProgressDto demoFeaturedGoalProgress();

  GoalProgressDto computeGoalProgress({
    required int savedMinor,
    required int targetMinor,
    required CurrencyDto currency,
  });

  PortfolioSummaryDto computePortfolioSummary({
    required List<GoalInputDto> goals,
    required CurrencyDto currency,
  });

  CurrencyMetadataDto currencyMetadata(CurrencyDto currency);

  /// Validates and normalizes a goal name using the Rust engine.
  ///
  /// Throws [GoalValidationException] with a clean Russian message on failure.
  String validateGoalName(String rawName);

  /// Parses a user-entered target amount into integer minor units using Rust.
  ///
  /// Throws [GoalValidationException] with a clean Russian message on failure.
  int parseTargetAmount(String rawInput, CurrencyDto currency);

  /// Validates a new goal's name and target amount and returns its initial
  /// progress preview (`savedMinor == 0`).
  ///
  /// Throws [GoalValidationException] with a clean Russian message on failure.
  NewGoalValidationDto validateAndPreviewNewGoal({
    required String rawName,
    required String rawTargetAmount,
    required CurrencyDto currency,
  });

  /// Validates a candidate deposit or withdrawal and computes the resulting
  /// balance and goal progress snapshot via Rust.
  ///
  /// Throws [GoalValidationException] with a clean Russian message on failure.
  ValidatedTransactionDto validateTransaction({
    required String rawAmount,
    required TransactionKindDto kind,
    required CurrencyDto goalCurrency,
    required CurrencyDto requestedCurrency,
    required int currentSavedMinor,
    required int targetMinor,
    String? rawNote,
  });

  /// Replays a goal's chronological (oldest-first) ledger entries to compute
  /// the authoritative [GoalProgressDto] via Rust.
  ///
  /// Throws [GoalValidationException] with a clean Russian message on failure.
  GoalProgressDto replayGoalLedger({
    required String goalId,
    required int targetMinor,
    required CurrencyDto goalCurrency,
    required List<LedgerEntryDto> entries,
  });

  /// Plans an append-only compensating reversal for [targetTransactionId]
  /// against a goal's chronological ledger via Rust.
  ///
  /// Throws [GoalValidationException] with a clean Russian message on failure.
  ReversalPlanDto planTransactionReversal({
    required String goalId,
    required int targetMinor,
    required CurrencyDto goalCurrency,
    required List<LedgerEntryDto> entries,
    required String targetTransactionId,
  });

  /// Builds all 6 canonical reduced rational exchange-rate pairs from official
  /// CBU decimal rate strings via Rust (zero floating-point arithmetic).
  ///
  /// Throws [GoalValidationException] with a clean Russian message on failure.
  List<RatePairDto> buildCbuRatePairs({
    required String usdToUzs,
    required String eurToUzs,
  });

  /// Composes an exact CBU pair, honoring both quote nominals.
  RatePairDto buildCbuQuotedRatePair({
    required CurrencyDto source,
    required CurrencyDto target,
    required String sourceRate,
    required int sourceNominal,
    required String targetRate,
    required int targetNominal,
  });

  /// Converts a non-negative minor-unit amount between currencies using exact
  /// rational arithmetic and Half-Up rounding via Rust.
  ///
  /// Throws [GoalValidationException] with a clean Russian message on failure.
  int convertMinorAmount({
    required int amountMinor,
    required CurrencyDto sourceCurrency,
    required CurrencyDto targetCurrency,
    required int rateNumerator,
    required int rateDenominator,
  });

  /// Converts a goal's four display summary amounts into [displayCurrency]
  /// without altering underlying goal accounting.
  ///
  /// Throws [GoalValidationException] with a clean Russian message on failure.
  ConvertedGoalDisplayDto convertGoalDisplay({
    required int savedMinor,
    required int targetMinor,
    required int remainingMinor,
    required int overfundedMinor,
    required CurrencyDto goalCurrency,
    required CurrencyDto displayCurrency,
    required int rateNumerator,
    required int rateDenominator,
  });

  /// Validates and converts a deposit entered in [originalCurrency] against a
  /// goal denominated in [goalCurrency] using an exact rational rate snapshot.
  ///
  /// Throws [GoalValidationException] with a clean Russian message on failure.
  ValidatedCrossCurrencyDepositDto validateCrossCurrencyDeposit({
    required String rawAmount,
    required CurrencyDto originalCurrency,
    required CurrencyDto goalCurrency,
    required int currentSavedMinor,
    required int targetMinor,
    required int rateNumerator,
    required int rateDenominator,
    String? rawNote,
  });

  /// Validates a deposit or withdrawal entered in [originalCurrency] against a
  /// goal denominated in [goalCurrency]. The converted amount is the exact
  /// accounting change; withdrawals above the balance are rejected.
  ///
  /// Throws [GoalValidationException] with a clean Russian message on failure.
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
  });

  String engineVersion();
}

/// Production calculation engine delegating all savings math and validation
/// to Rust via `flutter_rust_bridge`.
class RustSavingsEngine implements SavingsCalculationEngine {
  const RustSavingsEngine();

  @override
  GoalProgressDto demoFeaturedGoalProgress() {
    return rust_api.demoFeaturedGoalProgress();
  }

  @override
  GoalProgressDto computeGoalProgress({
    required int savedMinor,
    required int targetMinor,
    required CurrencyDto currency,
  }) {
    try {
      return rust_api.computeGoalProgress(
        savedMinor: toPlatformInt64(savedMinor),
        targetMinor: toPlatformInt64(targetMinor),
        currency: currency,
      );
    } catch (error) {
      throw _normalizeRustError(error);
    }
  }

  @override
  PortfolioSummaryDto computePortfolioSummary({
    required List<GoalInputDto> goals,
    required CurrencyDto currency,
  }) {
    try {
      return rust_api.computePortfolioSummary(goals: goals, currency: currency);
    } catch (error) {
      throw _normalizeRustError(error);
    }
  }

  @override
  CurrencyMetadataDto currencyMetadata(CurrencyDto currency) {
    return rust_api.currencyMetadata(currency: currency);
  }

  @override
  String validateGoalName(String rawName) {
    try {
      return rust_api.validateGoalNameApi(rawName: rawName);
    } catch (error) {
      throw _normalizeRustError(error);
    }
  }

  @override
  int parseTargetAmount(String rawInput, CurrencyDto currency) {
    try {
      return rust_api
          .parseTargetAmountApi(rawInput: rawInput, currency: currency)
          .toInt();
    } catch (error) {
      throw _normalizeRustError(error);
    }
  }

  @override
  NewGoalValidationDto validateAndPreviewNewGoal({
    required String rawName,
    required String rawTargetAmount,
    required CurrencyDto currency,
  }) {
    try {
      return rust_api.validateAndPreviewNewGoal(
        rawName: rawName,
        rawTargetAmount: rawTargetAmount,
        currency: currency,
      );
    } catch (error) {
      throw _normalizeRustError(error);
    }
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
    try {
      return rust_api.validateTransactionApi(
        rawAmount: rawAmount,
        kind: kind,
        goalCurrency: goalCurrency,
        requestedCurrency: requestedCurrency,
        currentSavedMinor: toPlatformInt64(currentSavedMinor),
        targetMinor: toPlatformInt64(targetMinor),
        rawNote: rawNote,
      );
    } catch (error) {
      throw _normalizeRustError(error);
    }
  }

  @override
  GoalProgressDto replayGoalLedger({
    required String goalId,
    required int targetMinor,
    required CurrencyDto goalCurrency,
    required List<LedgerEntryDto> entries,
  }) {
    try {
      return rust_api.replayGoalLedgerApi(
        goalId: goalId,
        targetMinor: toPlatformInt64(targetMinor),
        goalCurrency: goalCurrency,
        entries: entries,
      );
    } catch (error) {
      throw _normalizeRustError(error);
    }
  }

  @override
  ReversalPlanDto planTransactionReversal({
    required String goalId,
    required int targetMinor,
    required CurrencyDto goalCurrency,
    required List<LedgerEntryDto> entries,
    required String targetTransactionId,
  }) {
    try {
      return rust_api.planTransactionReversalApi(
        goalId: goalId,
        targetMinor: toPlatformInt64(targetMinor),
        goalCurrency: goalCurrency,
        entries: entries,
        targetTransactionId: targetTransactionId,
      );
    } catch (error) {
      throw _normalizeRustError(error);
    }
  }

  @override
  List<RatePairDto> buildCbuRatePairs({
    required String usdToUzs,
    required String eurToUzs,
  }) {
    try {
      return rust_api.buildCbuRatePairsApi(
        usdToUzs: usdToUzs,
        eurToUzs: eurToUzs,
      );
    } catch (error) {
      throw _normalizeRustError(error);
    }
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
    try {
      return rust_api.buildCbuQuotedRatePairApi(
        source: source,
        target: target,
        sourceRate: sourceRate,
        sourceNominal: sourceNominal,
        targetRate: targetRate,
        targetNominal: targetNominal,
      );
    } catch (error) {
      throw _normalizeRustError(error);
    }
  }

  @override
  int convertMinorAmount({
    required int amountMinor,
    required CurrencyDto sourceCurrency,
    required CurrencyDto targetCurrency,
    required int rateNumerator,
    required int rateDenominator,
  }) {
    try {
      return rust_api
          .convertMinorAmountApi(
            amountMinor: toPlatformInt64(amountMinor),
            sourceCurrency: sourceCurrency,
            targetCurrency: targetCurrency,
            rateNumerator: toPlatformInt64(rateNumerator),
            rateDenominator: toPlatformInt64(rateDenominator),
          )
          .toInt();
    } catch (error) {
      throw _normalizeRustError(error);
    }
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
    try {
      return rust_api.convertGoalDisplayApi(
        savedMinor: toPlatformInt64(savedMinor),
        targetMinor: toPlatformInt64(targetMinor),
        remainingMinor: toPlatformInt64(remainingMinor),
        overfundedMinor: toPlatformInt64(overfundedMinor),
        goalCurrency: goalCurrency,
        displayCurrency: displayCurrency,
        rateNumerator: toPlatformInt64(rateNumerator),
        rateDenominator: toPlatformInt64(rateDenominator),
      );
    } catch (error) {
      throw _normalizeRustError(error);
    }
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
    try {
      return rust_api.validateCrossCurrencyDepositApi(
        rawAmount: rawAmount,
        originalCurrency: originalCurrency,
        goalCurrency: goalCurrency,
        currentSavedMinor: toPlatformInt64(currentSavedMinor),
        targetMinor: toPlatformInt64(targetMinor),
        rateNumerator: toPlatformInt64(rateNumerator),
        rateDenominator: toPlatformInt64(rateDenominator),
        rawNote: rawNote,
      );
    } catch (error) {
      throw _normalizeRustError(error);
    }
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
    try {
      return rust_api.validateCrossCurrencyTransactionApi(
        kind: kind,
        rawAmount: rawAmount,
        originalCurrency: originalCurrency,
        goalCurrency: goalCurrency,
        currentSavedMinor: toPlatformInt64(currentSavedMinor),
        targetMinor: toPlatformInt64(targetMinor),
        rateNumerator: toPlatformInt64(rateNumerator),
        rateDenominator: toPlatformInt64(rateDenominator),
        rawNote: rawNote,
      );
    } catch (error) {
      throw _normalizeRustError(error);
    }
  }

  @override
  String engineVersion() {
    return rust_api.engineVersion();
  }

  static GoalValidationException _normalizeRustError(Object error) {
    if (error is GoalValidationException) {
      return error;
    }

    String rawMessage;
    if (error is String) {
      rawMessage = error;
    } else if (error is AnyhowException) {
      rawMessage = error.message;
    } else if (error is PanicException) {
      rawMessage = error.message;
    } else {
      rawMessage = error.toString();
    }

    final cleaned = _cleanErrorMessage(rawMessage);
    return GoalValidationException(
      cleaned.isEmpty ? 'Проверьте корректность введённых данных.' : cleaned,
    );
  }

  static String _cleanErrorMessage(String input) {
    var message = input.trim();

    // Strip common FFI / Dart exception wrapper prefixes if present.
    const wrapperPrefixes = <String>[
      'AnyhowException(',
      'PanicException(',
      'FrbException(',
    ];
    for (final prefix in wrapperPrefixes) {
      if (message.startsWith(prefix) && message.endsWith(')')) {
        message = message.substring(prefix.length, message.length - 1).trim();
      }
    }

    if (message.startsWith('Exception:')) {
      message = message.substring('Exception:'.length).trim();
    }

    // Drop any appended native stack backtrace section.
    final backtraceIndex = message.indexOf('\nStack backtrace:');
    if (backtraceIndex != -1) {
      message = message.substring(0, backtraceIndex).trim();
    }

    return message;
  }
}
