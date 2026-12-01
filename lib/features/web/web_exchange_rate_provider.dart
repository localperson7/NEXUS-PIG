import 'dart:async';
import 'dart:convert';

import 'package:nexus_pig/features/exchange/data/cbu_exchange_rate_provider.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_provider.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';

import 'web_storage_bridge_stub.dart'
    if (dart.library.js_interop) 'web_storage_bridge_web.dart';

/// Browser exchange-rate provider backed by the fixed-purpose Netlify Function
/// `/api/cbu-rates` (which queries `https://cbu.uz/en/arkhiv-kursov-valyut/json/`
/// server-side and returns validated `USD` & `EUR` records).
class WebCbuExchangeRateProvider implements ExchangeRateProvider {
  WebCbuExchangeRateProvider({
    PlatformWebStorage? storage,
    this.rawJsonFetcher,
    this.endpointPath = '/api/cbu-rates',
    this.timeout = const Duration(seconds: 8),
    DateTime Function()? clock,
  }) : _storage = storage ?? PlatformWebStorage(),
       _clock = clock ?? DateTime.now;

  final PlatformWebStorage _storage;
  final Future<String> Function()? rawJsonFetcher;
  final String endpointPath;
  final Duration timeout;
  final DateTime Function() _clock;

  @override
  String get providerId => CbuExchangeRateProvider.cbuProviderId;

  @override
  String get providerLabel => CbuExchangeRateProvider.cbuProviderLabel;

  @override
  Future<List<ExchangeRateSnapshot>> fetchAllPairs(
    SavingsCalculationEngine engine,
  ) async {
    final rawJson = await _fetchRawJson();
    final parsed = _parsePayload(rawJson);
    final retrievedAt = _clock().toUtc();

    try {
      final pairs = engine.buildCbuRatePairs(
        usdToUzs: parsed.usdRate,
        eurToUzs: parsed.eurRate,
      );
      return pairs
          .map(
            (pair) => ExchangeRateSnapshot(
              sourceCurrency: pair.sourceCurrency,
              targetCurrency: pair.targetCurrency,
              rateNumerator: pair.rateNumerator.toInt(),
              rateDenominator: pair.rateDenominator.toInt(),
              rateDisplay: pair.rateDisplay,
              providerId: providerId,
              providerLabel: providerLabel,
              isOfficial: true,
              isTestFixture: false,
              effectiveAt: parsed.effectiveAt,
              retrievedAt: retrievedAt,
            ),
          )
          .toList(growable: false);
    } on GoalValidationException catch (error) {
      throw ExchangeRateFetchException(
        'Некорректные значения курсов от ЦБ РУз: ${error.message}',
      );
    } catch (_) {
      throw const ExchangeRateFetchException(
        'Не удалось рассчитать пары курсов валют.',
      );
    }
  }

  Future<String> _fetchRawJson() async {
    final custom = rawJsonFetcher;
    if (custom != null) {
      try {
        return await custom().timeout(timeout);
      } on TimeoutException {
        throw const ExchangeRateFetchException(
          'Превышено время ожидания ответа от сервера курсов.',
        );
      } on ExchangeRateFetchException {
        rethrow;
      } catch (_) {
        throw const ExchangeRateFetchException(
          'Нет подключения к серверу курсов. Используются сохранённые курсы.',
        );
      }
    }

    try {
      return await _storage.fetchGetText(endpointPath, timeout: timeout);
    } on TimeoutException {
      throw const ExchangeRateFetchException(
        'Превышено время ожидания ответа от сервера курсов.',
      );
    } on WebStorageWriteException catch (error) {
      throw ExchangeRateFetchException(error.message);
    } catch (_) {
      throw const ExchangeRateFetchException(
        'Не удалось обновить курсы валют. Используются сохранённые курсы.',
      );
    }
  }

  static ({String usdRate, String eurRate, DateTime effectiveAt})
  _parsePayload(String rawJson) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException {
      throw const ExchangeRateFetchException(
        'Некорректный JSON-ответ от сервера курсов ЦБ РУз.',
      );
    }
    if (decoded is! List) {
      throw const ExchangeRateFetchException(
        'Неожиданный формат ответа курсов валют (ожидался список).',
      );
    }

    String? usdRate;
    String? eurRate;
    DateTime? usdDate;
    DateTime? eurDate;

    for (final item in decoded) {
      if (item is! Map) continue;
      final ccy = item['Ccy']?.toString().trim().toUpperCase();
      if (ccy == 'USD') {
        final entry = _extractEntry(item, 'USD');
        usdRate = entry.rate;
        usdDate = entry.date;
      } else if (ccy == 'EUR') {
        final entry = _extractEntry(item, 'EUR');
        eurRate = entry.rate;
        eurDate = entry.date;
      }
    }

    if (usdRate == null || eurRate == null || usdDate == null || eurDate == null) {
      throw const ExchangeRateFetchException(
        'В ответе сервера отсутствуют обязательные курсы USD и EUR.',
      );
    }

    return (
      usdRate: usdRate,
      eurRate: eurRate,
      effectiveAt: usdDate.isAfter(eurDate) ? usdDate : eurDate,
    );
  }

  static ({String rate, DateTime date}) _extractEntry(
    Map<dynamic, dynamic> item,
    String code,
  ) {
    final nominal = item['Nominal']?.toString().trim() ?? '';
    if (nominal != '1') {
      throw ExchangeRateFetchException(
        'Неподдерживаемый номинал ЦБ РУз для $code ($nominal).',
      );
    }
    final rate = item['Rate']?.toString().trim() ?? '';
    if (!RegExp(r'^\d+(\.\d+)?$').hasMatch(rate) ||
        double.tryParse(rate) == null ||
        double.parse(rate) <= 0) {
      throw ExchangeRateFetchException(
        'Некорректное значение курса $code от ЦБ РУз.',
      );
    }
    final rawDate = item['Date']?.toString().trim() ?? '';
    final match = RegExp(r'^(\d{2})\.(\d{2})\.(\d{4})$').firstMatch(rawDate);
    if (match == null) {
      throw ExchangeRateFetchException(
        'Некорректная дата курса $code от ЦБ РУз.',
      );
    }
    final day = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final year = int.parse(match.group(3)!);
    final parsedDate = DateTime.utc(year, month, day);
    if (parsedDate.year != year ||
        parsedDate.month != month ||
        parsedDate.day != day) {
      throw ExchangeRateFetchException(
        'Невалидная календарная дата курса $code.',
      );
    }
    return (rate: rate, date: parsedDate);
  }
}
