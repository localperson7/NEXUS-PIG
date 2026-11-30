import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

void main() {
  group('MoneyFormatter.currencyCode', () {
    test('returns expected ISO codes for all supported currencies', () {
      expect(MoneyFormatter.currencyCode(CurrencyDto.uzs), 'UZS');
      expect(MoneyFormatter.currencyCode(CurrencyDto.usd), 'USD');
      expect(MoneyFormatter.currencyCode(CurrencyDto.eur), 'EUR');
    });
  });

  group('MoneyFormatter.formatNumberOnly', () {
    test('formats numeric portion without currency code', () {
      expect(MoneyFormatter.formatNumberOnly(4250000, CurrencyDto.uzs), '4 250 000');
      expect(MoneyFormatter.formatNumberOnly(125050, CurrencyDto.usd), '1 250.50');
      expect(MoneyFormatter.formatNumberOnly(-50, CurrencyDto.eur), '-0.50');
    });
  });

  group('MoneyFormatter.formatAmount', () {
    test('formats UZS with 0 decimal places and space thousands separators', () {
      expect(MoneyFormatter.formatAmount(0, CurrencyDto.uzs), '0 UZS');
      expect(MoneyFormatter.formatAmount(5, CurrencyDto.uzs), '5 UZS');
      expect(MoneyFormatter.formatAmount(999, CurrencyDto.uzs), '999 UZS');
      expect(MoneyFormatter.formatAmount(1000, CurrencyDto.uzs), '1 000 UZS');
      expect(
        MoneyFormatter.formatAmount(4250000, CurrencyDto.uzs),
        '4 250 000 UZS',
      );
      expect(
        MoneyFormatter.formatAmount(12750000, CurrencyDto.uzs),
        '12 750 000 UZS',
      );
      expect(
        MoneyFormatter.formatAmount(17000000, CurrencyDto.uzs),
        '17 000 000 UZS',
      );
      expect(
        MoneyFormatter.formatAmount(999999999999, CurrencyDto.uzs),
        '999 999 999 999 UZS',
      );
      expect(
        MoneyFormatter.formatAmount(1000000000000, CurrencyDto.uzs),
        '1 000 000 000 000 UZS',
      );
    });

    test('formats negative UZS amounts deterministically', () {
      expect(MoneyFormatter.formatAmount(-1, CurrencyDto.uzs), '-1 UZS');
      expect(MoneyFormatter.formatAmount(-1000, CurrencyDto.uzs), '-1 000 UZS');
      expect(
        MoneyFormatter.formatAmount(-4250000, CurrencyDto.uzs),
        '-4 250 000 UZS',
      );
    });

    test('formats USD with 2 decimal places and space thousands separators', () {
      expect(MoneyFormatter.formatAmount(0, CurrencyDto.usd), '0.00 USD');
      expect(MoneyFormatter.formatAmount(5, CurrencyDto.usd), '0.05 USD');
      expect(MoneyFormatter.formatAmount(99, CurrencyDto.usd), '0.99 USD');
      expect(MoneyFormatter.formatAmount(100, CurrencyDto.usd), '1.00 USD');
      expect(
        MoneyFormatter.formatAmount(125050, CurrencyDto.usd),
        '1 250.50 USD',
      );
      expect(
        MoneyFormatter.formatAmount(1234567890, CurrencyDto.usd),
        '12 345 678.90 USD',
      );
      expect(MoneyFormatter.formatAmount(-5, CurrencyDto.usd), '-0.05 USD');
      expect(
        MoneyFormatter.formatAmount(-125050, CurrencyDto.usd),
        '-1 250.50 USD',
      );
    });

    test('formats EUR with 2 decimal places and space thousands separators', () {
      expect(MoneyFormatter.formatAmount(0, CurrencyDto.eur), '0.00 EUR');
      expect(MoneyFormatter.formatAmount(50, CurrencyDto.eur), '0.50 EUR');
      expect(
        MoneyFormatter.formatAmount(125050, CurrencyDto.eur),
        '1 250.50 EUR',
      );
      expect(
        MoneyFormatter.formatAmount(98765432101, CurrencyDto.eur),
        '987 654 321.01 EUR',
      );
      expect(
        MoneyFormatter.formatAmount(-9999, CurrencyDto.eur),
        '-99.99 EUR',
      );
    });
  });

  group('MoneyFormatter.formatProgressBps', () {
    test('clamps negative values to 0%', () {
      expect(MoneyFormatter.formatProgressBps(-1), '0%');
      expect(MoneyFormatter.formatProgressBps(-5000), '0%');
    });

    test('omits decimal point for exact whole percentages', () {
      expect(MoneyFormatter.formatProgressBps(0), '0%');
      expect(MoneyFormatter.formatProgressBps(100), '1%');
      expect(MoneyFormatter.formatProgressBps(2500), '25%');
      expect(MoneyFormatter.formatProgressBps(5000), '50%');
      expect(MoneyFormatter.formatProgressBps(10000), '100%');
      expect(MoneyFormatter.formatProgressBps(15000), '150%');
    });

    test('formats fractional basis points with integer half-up tenths rounding', () {
      expect(MoneyFormatter.formatProgressBps(4), '0%');
      expect(MoneyFormatter.formatProgressBps(5), '0.1%');
      expect(MoneyFormatter.formatProgressBps(10), '0.1%');
      expect(MoneyFormatter.formatProgressBps(2550), '25.5%');
      expect(MoneyFormatter.formatProgressBps(2554), '25.5%');
      expect(MoneyFormatter.formatProgressBps(2555), '25.6%');
      expect(MoneyFormatter.formatProgressBps(2595), '26%');
      expect(MoneyFormatter.formatProgressBps(9990), '99.9%');
      expect(MoneyFormatter.formatProgressBps(9995), '100%');
    });
  });

  group('MoneyFormatter.formatGoalCountRu', () {
    test('applies Russian pluralization rules accurately', () {
      expect(MoneyFormatter.formatGoalCountRu(0), '0 целей');
      expect(MoneyFormatter.formatGoalCountRu(1), '1 цель');
      expect(MoneyFormatter.formatGoalCountRu(2), '2 цели');
      expect(MoneyFormatter.formatGoalCountRu(3), '3 цели');
      expect(MoneyFormatter.formatGoalCountRu(4), '4 цели');
      expect(MoneyFormatter.formatGoalCountRu(5), '5 целей');
      expect(MoneyFormatter.formatGoalCountRu(10), '10 целей');
      expect(MoneyFormatter.formatGoalCountRu(11), '11 целей');
      expect(MoneyFormatter.formatGoalCountRu(12), '12 целей');
      expect(MoneyFormatter.formatGoalCountRu(13), '13 целей');
      expect(MoneyFormatter.formatGoalCountRu(14), '14 целей');
      expect(MoneyFormatter.formatGoalCountRu(21), '21 цель');
      expect(MoneyFormatter.formatGoalCountRu(22), '22 цели');
      expect(MoneyFormatter.formatGoalCountRu(25), '25 целей');
      expect(MoneyFormatter.formatGoalCountRu(101), '101 цель');
      expect(MoneyFormatter.formatGoalCountRu(111), '111 целей');
      expect(MoneyFormatter.formatGoalCountRu(112), '112 целей');
      expect(MoneyFormatter.formatGoalCountRu(124), '124 цели');
    });
  });

  group('MoneyFormatter.formatActiveGoalCountRu', () {
    test('applies Russian pluralization for active goals', () {
      expect(MoneyFormatter.formatActiveGoalCountRu(1), '1 активная цель');
      expect(MoneyFormatter.formatActiveGoalCountRu(2), '2 активные цели');
      expect(MoneyFormatter.formatActiveGoalCountRu(5), '5 активных целей');
      expect(MoneyFormatter.formatActiveGoalCountRu(11), '11 активных целей');
      expect(MoneyFormatter.formatActiveGoalCountRu(21), '21 активная цель');
    });
  });

  group('MoneyFormatter.formatDeadlineRu', () {
    test('formats calendar dates using concise Russian month names', () {
      expect(
        MoneyFormatter.formatDeadlineRu(DateTime.utc(2026, 12, 15)),
        '15 дек 2026',
      );
      expect(
        MoneyFormatter.formatDeadlineRu(DateTime.utc(2027, 5, 1)),
        '1 мая 2027',
      );
    });
  });

  group('MoneyFormatter.formatTargetInputSeed', () {
    test('formats edit input seed cleanly for UZS, USD, and EUR', () {
      expect(
        MoneyFormatter.formatTargetInputSeed(17000000, CurrencyDto.uzs),
        '17 000 000',
      );
      expect(
        MoneyFormatter.formatTargetInputSeed(125050, CurrencyDto.usd),
        '1 250.50',
      );
      expect(
        MoneyFormatter.formatTargetInputSeed(125000, CurrencyDto.usd),
        '1 250',
      );
      expect(
        MoneyFormatter.formatTargetInputSeed(9900, CurrencyDto.eur),
        '99',
      );
    });
  });

  group('MoneyFormatter.formatTransactionDateTimeRu', () {
    test('formats local date and time with concise Russian month names', () {
      final dt = DateTime(2026, 11, 30, 19, 5);
      expect(MoneyFormatter.formatTransactionDateTimeRu(dt), '30 ноя, 19:05');
    });
  });

  group('MoneyFormatter.formatTransactionCountRu', () {
    test('applies Russian pluralization for transaction counts', () {
      expect(MoneyFormatter.formatTransactionCountRu(0), '0 записей');
      expect(MoneyFormatter.formatTransactionCountRu(1), '1 запись');
      expect(MoneyFormatter.formatTransactionCountRu(2), '2 записи');
      expect(MoneyFormatter.formatTransactionCountRu(5), '5 записей');
      expect(MoneyFormatter.formatTransactionCountRu(11), '11 записей');
      expect(MoneyFormatter.formatTransactionCountRu(21), '21 запись');
    });
  });
}
