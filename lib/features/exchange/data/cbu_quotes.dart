import 'dart:convert';

import 'package:nexus_pig/features/exchange/domain/exchange_rate_provider.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

typedef _Quote = ({String rate, int nominal, DateTime? date});

const cbuProviderId = 'cbu_uz';
const cbuProviderLabel = 'ЦБ РУз (cbu.uz)';

/// Shared interpretation of the official feed and the fixed-purpose proxy.
List<ExchangeRateSnapshot> parseCbuSnapshots(
  String rawJson,
  SavingsCalculationEngine engine,
  DateTime retrievedAt,
) {
  final Object? decoded;
  try {
    decoded = jsonDecode(rawJson);
  } on FormatException {
    throw const ExchangeRateFetchException(
      'Некорректный JSON-ответ от ЦБ РУз.',
    );
  }
  if (decoded is! List) {
    throw const ExchangeRateFetchException(
      'В ответе ЦБ РУз ожидался список валют.',
    );
  }

  final quotes = <CurrencyDto, _Quote>{
    CurrencyDto.uzs: (rate: '1', nominal: 1, date: null),
  };
  for (final item in decoded) {
    if (item is! Map) continue;
    final code = item['Ccy']?.toString().trim().toUpperCase() ?? '';
    final currency = tryCurrencyDtoFromDbCode(code);
    if (currency == null || currency == CurrencyDto.uzs) continue;
    if (quotes.containsKey(currency)) {
      throw ExchangeRateFetchException(
        'В ответе ЦБ РУз несколько котировок $code.',
      );
    }
    quotes[currency] = _parseQuote(item, code);
  }

  // Older deployments of the proxy returned these two currencies only.
  if (!quotes.containsKey(CurrencyDto.usd) ||
      !quotes.containsKey(CurrencyDto.eur)) {
    throw const ExchangeRateFetchException(
      'В ответе ЦБ РУз отсутствуют курсы USD или EUR.',
    );
  }

  final snapshots = <ExchangeRateSnapshot>[];
  try {
    for (final MapEntry(key: source, value: from) in quotes.entries) {
      for (final MapEntry(key: target, value: to) in quotes.entries) {
        if (source == target) continue;
        final pair = engine.buildCbuQuotedRatePair(
          source: source,
          target: target,
          sourceRate: from.rate,
          sourceNominal: from.nominal,
          targetRate: to.rate,
          targetNominal: to.nominal,
        );
        // The cross-rate cannot be newer than either of its two official quotes.
        final date =
            from.date == null ||
                (to.date != null && to.date!.isBefore(from.date!))
            ? to.date!
            : from.date!;
        snapshots.add(
          ExchangeRateSnapshot(
            sourceCurrency: source,
            targetCurrency: target,
            rateNumerator: pair.rateNumerator.toInt(),
            rateDenominator: pair.rateDenominator.toInt(),
            rateDisplay: pair.rateDisplay,
            providerId: cbuProviderId,
            providerLabel: cbuProviderLabel,
            effectiveAt: date,
            retrievedAt: retrievedAt,
          ),
        );
      }
    }
  } on GoalValidationException catch (error) {
    throw ExchangeRateFetchException(
      'Некорректные значения курсов от ЦБ РУз: ${error.message}',
    );
  }
  return snapshots;
}

_Quote _parseQuote(Map<dynamic, dynamic> item, String code) {
  final nominalText = item['Nominal']?.toString().trim() ?? '';
  final nominal = int.tryParse(nominalText);
  if (!RegExp(r'^\d{1,10}$').hasMatch(nominalText) ||
      nominal == null ||
      nominal < 1 ||
      nominal > 0xffffffff) {
    throw ExchangeRateFetchException('Некорректный номинал ЦБ РУз для $code.');
  }
  final rate = item['Rate']?.toString().trim() ?? '';
  if (!RegExp(r'^\d+(\.\d{1,12})?$').hasMatch(rate) ||
      !RegExp(r'[1-9]').hasMatch(rate)) {
    throw ExchangeRateFetchException('Некорректный курс ЦБ РУз для $code.');
  }
  final dateMatch = RegExp(r'^(\d{2})\.(\d{2})\.(\d{4})$')
      .firstMatch(item['Date']?.toString().trim() ?? '');
  if (dateMatch == null) {
    throw ExchangeRateFetchException(
      'Некорректный формат даты курса ЦБ РУз для $code.',
    );
  }
  final day = int.parse(dateMatch[1]!);
  final month = int.parse(dateMatch[2]!);
  final year = int.parse(dateMatch[3]!);
  final date = DateTime.utc(year, month, day);
  if (year < 2000 ||
      date.year != year ||
      date.month != month ||
      date.day != day) {
    throw ExchangeRateFetchException(
      'Некорректная дата курса ЦБ РУз для $code.',
    );
  }
  return (rate: rate, nominal: nominal, date: date);
}
