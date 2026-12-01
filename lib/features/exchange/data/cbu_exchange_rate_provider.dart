import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:nexus_pig/features/exchange/domain/exchange_rate_provider.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';

/// Official Central Bank of Uzbekistan (ЦБ РУз) public exchange-rate provider.
///
/// Fetches the public government reference JSON endpoint
/// `https://cbu.uz/en/arkhiv-kursov-valyut/json/` without API keys or secrets,
/// validates `USD` and `EUR` entries (`Nominal == "1"`), and delegates exact
/// rational pair derivation strictly to the Rust [SavingsCalculationEngine].
class CbuExchangeRateProvider implements ExchangeRateProvider {
  CbuExchangeRateProvider({
    this.rawJsonFetcher,
    this.timeout = defaultTimeout,
    Uri? endpoint,
    DateTime Function()? clock,
  }) : _endpoint = endpoint ?? endpointUri,
       _clock = clock ?? DateTime.now;

  /// Stable provider identifier persisted in SQLite.
  static const String cbuProviderId = 'cbu_uz';

  /// User-facing provider label.
  static const String cbuProviderLabel = 'ЦБ РУз (cbu.uz)';

  /// Public official CBU JSON endpoint (zero API keys, zero telemetry).
  static final Uri endpointUri = Uri.parse(
    'https://cbu.uz/en/arkhiv-kursov-valyut/json/',
  );

  /// Strict connection & request timeout.
  static const Duration defaultTimeout = Duration(seconds: 8);
  static const int _maxResponseBytes = 1024 * 1024;
  static const _responseTooLarge = ExchangeRateFetchException(
    'Ответ сервера ЦБ РУз превышает допустимый размер.',
  );

  /// Optional raw JSON fetcher override for deterministic offline testing.
  final Future<String> Function()? rawJsonFetcher;

  /// Connection and request timeout applied to CBU fetches.
  final Duration timeout;

  final Uri _endpoint;
  final DateTime Function() _clock;

  @override
  String get providerId => cbuProviderId;

  @override
  String get providerLabel => cbuProviderLabel;

  @override
  Future<List<ExchangeRateSnapshot>> fetchAllPairs(
    SavingsCalculationEngine engine,
  ) async {
    final rawJson = await _fetchRawJson();
    final parsed = _parseCbuPayload(rawJson);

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
    final customFetcher = rawJsonFetcher;
    if (customFetcher != null) {
      try {
        return await customFetcher().timeout(timeout);
      } on TimeoutException {
        throw const ExchangeRateFetchException(
          'Превышено время ожидания ответа от ЦБ РУз.',
        );
      } on ExchangeRateFetchException {
        rethrow;
      } catch (_) {
        throw const ExchangeRateFetchException(
          'Не удалось загрузить курсы валют от ЦБ РУз. Проверьте подключение к интернету.',
        );
      }
    }

    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(_endpoint).timeout(timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(timeout);

      if (response.statusCode != HttpStatus.ok) {
        throw ExchangeRateFetchException(
          'Сервер ЦБ РУз вернул ошибку (HTTP ${response.statusCode}).',
        );
      }

      if (response.contentLength > _maxResponseBytes) {
        throw _responseTooLarge;
      }

      // Count the decoded bytes as they arrive, including for chunked or
      // automatically decompressed responses.
      final buffer = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        if (chunk.length > _maxResponseBytes - buffer.length) {
          throw _responseTooLarge;
        }
        buffer.add(chunk);
      }
      return utf8.decode(buffer.takeBytes());
    } on TimeoutException {
      throw const ExchangeRateFetchException(
        'Превышено время ожидания ответа от ЦБ РУз.',
      );
    } on ExchangeRateFetchException {
      rethrow;
    } on SocketException {
      throw const ExchangeRateFetchException(
        'Нет подключения к интернету. Используются сохранённые курсы.',
      );
    } on HttpException {
      throw const ExchangeRateFetchException(
        'Ошибка при получении курсов валют от ЦБ РУз.',
      );
    } catch (_) {
      throw const ExchangeRateFetchException(
        'Не удалось обновить курсы валют от ЦБ РУз.',
      );
    } finally {
      client.close(force: true);
    }
  }

  static _ParsedCbuRates _parseCbuPayload(String rawJson) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException {
      throw const ExchangeRateFetchException(
        'Некорректный JSON-ответ от сервера ЦБ РУз.',
      );
    }

    if (decoded is! List) {
      throw const ExchangeRateFetchException(
        'Неожиданный формат ответа ЦБ РУз (ожидался список валют).',
      );
    }

    _CbuCurrencyEntry? usd;
    _CbuCurrencyEntry? eur;

    for (final item in decoded) {
      if (item is! Map) {
        continue;
      }
      final ccy = item['Ccy']?.toString().trim().toUpperCase();
      if (ccy == 'USD') {
        usd = _extractCurrencyEntry(item, 'USD');
      } else if (ccy == 'EUR') {
        eur = _extractCurrencyEntry(item, 'EUR');
      }
    }

    if (usd == null || eur == null) {
      throw const ExchangeRateFetchException(
        'В ответе ЦБ РУз отсутствуют обязательные курсы USD и EUR.',
      );
    }

    final effectiveAt = usd.effectiveAt.isAfter(eur.effectiveAt)
        ? usd.effectiveAt
        : eur.effectiveAt;

    return _ParsedCbuRates(
      usdRate: usd.rateString,
      eurRate: eur.rateString,
      effectiveAt: effectiveAt,
    );
  }

  static _CbuCurrencyEntry _extractCurrencyEntry(
    Map<dynamic, dynamic> map,
    String code,
  ) {
    final nominal = map['Nominal']?.toString().trim();
    if (nominal != '1') {
      throw ExchangeRateFetchException(
        'Неподдерживаемый номинал ЦБ РУз для $code: "${nominal ?? ''}".',
      );
    }

    final rawRate = map['Rate']?.toString().trim() ?? '';
    if (rawRate.isEmpty) {
      throw ExchangeRateFetchException(
        'В ответе ЦБ РУз отсутствует значение курса для $code.',
      );
    }

    final rawDate = map['Date']?.toString().trim() ?? '';
    final effectiveAt = _parseCbuDate(rawDate, code);

    return _CbuCurrencyEntry(rateString: rawRate, effectiveAt: effectiveAt);
  }

  static DateTime _parseCbuDate(String rawDate, String code) {
    final parts = rawDate.split('.');
    if (parts.length != 3) {
      throw ExchangeRateFetchException(
        'Некорректный формат даты курса ЦБ РУз для $code: "$rawDate".',
      );
    }

    final day = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final year = int.tryParse(parts[2]);
    if (day == null ||
        month == null ||
        year == null ||
        year < 2000 ||
        month < 1 ||
        month > 12 ||
        day < 1 ||
        day > 31) {
      throw ExchangeRateFetchException(
        'Некорректная дата курса ЦБ РУз для $code: "$rawDate".',
      );
    }

    final parsed = DateTime.utc(year, month, day);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      throw ExchangeRateFetchException(
        'Несуществующая дата курса ЦБ РУз для $code: "$rawDate".',
      );
    }
    return parsed;
  }
}

class _CbuCurrencyEntry {
  const _CbuCurrencyEntry({
    required this.rateString,
    required this.effectiveAt,
  });

  final String rateString;
  final DateTime effectiveAt;
}

class _ParsedCbuRates {
  const _ParsedCbuRates({
    required this.usdRate,
    required this.eurRate,
    required this.effectiveAt,
  });

  final String usdRate;
  final String eurRate;
  final DateTime effectiveAt;
}
