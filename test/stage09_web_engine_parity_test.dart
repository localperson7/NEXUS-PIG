import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/web/web_savings_engine.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

import 'support/history_app_fixture.dart';

void main() {
  setUpAll(initializeHistoryRust);

  const rust = RustSavingsEngine();
  const web = WebSavingsEngine();

  test('WebSavingsEngine matches RustSavingsEngine on progress, parsing, CBU rates, cross-currency and ledger replay', () {
    // 1. Goal progress & Half-Up rounding boundaries
    for (final (saved, target, ccy) in [
      (0, 17000000, CurrencyDto.uzs),
      (9999, 10000, CurrencyDto.uzs),
      (1, 20000, CurrencyDto.usd),
      (1, 20001, CurrencyDto.usd),
      (10000, 10000, CurrencyDto.eur),
      (11500, 10000, CurrencyDto.eur),
      (450000000000000, 900000000000000, CurrencyDto.uzs),
    ]) {
      final r = rust.computeGoalProgress(
        savedMinor: saved,
        targetMinor: target,
        currency: ccy,
      );
      final w = web.computeGoalProgress(
        savedMinor: saved,
        targetMinor: target,
        currency: ccy,
      );
      expect(w.clampedProgressBps, r.clampedProgressBps);
      expect(w.rawProgressBps, r.rawProgressBps);
      expect(w.remainingMinor, r.remainingMinor);
      expect(w.overfundedMinor, r.overfundedMinor);
      expect(w.isCompleted, r.isCompleted);
      expect(w.isOverfunded, r.isOverfunded);
    }

    // 2. Parsing
    expect(web.parseTargetAmount('17 000 000', CurrencyDto.uzs),
        rust.parseTargetAmount('17 000 000', CurrencyDto.uzs));
    expect(web.parseTargetAmount('1234.56', CurrencyDto.usd),
        rust.parseTargetAmount('1234.56', CurrencyDto.usd));
    expect(web.parseTargetAmount('0,5', CurrencyDto.eur),
        rust.parseTargetAmount('0,5', CurrencyDto.eur));

    // 3. CBU rate pairs & cross-currency conversion
    final rPairs = rust.buildCbuRatePairs(
      usdToUzs: '12017.70',
      eurToUzs: '13179.81',
    );
    final wPairs = web.buildCbuRatePairs(
      usdToUzs: '12017.70',
      eurToUzs: '13179.81',
    );
    expect(wPairs.length, rPairs.length);
    for (var i = 0; i < rPairs.length; i++) {
      expect(wPairs[i].sourceCurrency, rPairs[i].sourceCurrency);
      expect(wPairs[i].targetCurrency, rPairs[i].targetCurrency);
      expect(wPairs[i].rateNumerator, rPairs[i].rateNumerator);
      expect(wPairs[i].rateDenominator, rPairs[i].rateDenominator);
      expect(wPairs[i].rateDisplay, rPairs[i].rateDisplay);
    }

    final usdToUzs = rPairs.firstWhere(
      (p) =>
          p.sourceCurrency == CurrencyDto.usd &&
          p.targetCurrency == CurrencyDto.uzs,
    );
    final rCross = rust.validateCrossCurrencyTransaction(
      kind: TransactionKindDto.deposit,
      rawAmount: '50.00',
      originalCurrency: CurrencyDto.usd,
      goalCurrency: CurrencyDto.uzs,
      currentSavedMinor: 1000000,
      targetMinor: 17000000,
      rateNumerator: usdToUzs.rateNumerator,
      rateDenominator: usdToUzs.rateDenominator,
    );
    final wCross = web.validateCrossCurrencyTransaction(
      kind: TransactionKindDto.deposit,
      rawAmount: '50.00',
      originalCurrency: CurrencyDto.usd,
      goalCurrency: CurrencyDto.uzs,
      currentSavedMinor: 1000000,
      targetMinor: 17000000,
      rateNumerator: usdToUzs.rateNumerator,
      rateDenominator: usdToUzs.rateDenominator,
    );
    expect(wCross.convertedAmountMinor, rCross.convertedAmountMinor);
    expect(wCross.resultingSavedMinor, rCross.resultingSavedMinor);
    expect(
      wCross.resultingProgress.rawProgressBps,
      rCross.resultingProgress.rawProgressBps,
    );

    // 4. Ledger replay & reversal plan
    final entries = [
      const LedgerEntryDto(
        id: 't1',
        goalId: 'g1',
        kind: TransactionKindDto.deposit,
        amountMinor: 1000000,
        currency: CurrencyDto.uzs,
      ),
      const LedgerEntryDto(
        id: 't2',
        goalId: 'g1',
        kind: TransactionKindDto.withdrawal,
        amountMinor: 250000,
        currency: CurrencyDto.uzs,
      ),
    ];
    final rReplay = rust.replayGoalLedger(
      goalId: 'g1',
      targetMinor: 1000000,
      goalCurrency: CurrencyDto.uzs,
      entries: entries,
    );
    final wReplay = web.replayGoalLedger(
      goalId: 'g1',
      targetMinor: 1000000,
      goalCurrency: CurrencyDto.uzs,
      entries: entries,
    );
    expect(wReplay.savedMinor, rReplay.savedMinor);
    expect(wReplay.rawProgressBps, rReplay.rawProgressBps);

    final rRev = rust.planTransactionReversal(
      goalId: 'g1',
      targetMinor: 1000000,
      goalCurrency: CurrencyDto.uzs,
      entries: entries,
      targetTransactionId: 't2',
    );
    final wRev = web.planTransactionReversal(
      goalId: 'g1',
      targetMinor: 1000000,
      goalCurrency: CurrencyDto.uzs,
      entries: entries,
      targetTransactionId: 't2',
    );
    expect(wRev.reversalKind, rRev.reversalKind);
    expect(wRev.amountMinor, rRev.amountMinor);
    expect(wRev.resultingSavedMinor, rRev.resultingSavedMinor);
  });
}
