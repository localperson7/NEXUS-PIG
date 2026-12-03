import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:nexus_pig/features/exchange/data/cbu_quotes.dart' as cbu;
import 'package:nexus_pig/features/exchange/domain/exchange_rate_provider.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';

/// Official Central Bank of Uzbekistan (ЦБ РУз) public exchange-rate provider.
///
/// Fetches the public government reference JSON endpoint
/// `https://cbu.uz/en/arkhiv-kursov-valyut/json/` without API keys or secrets,
/// validates official quotes and their nominals, and delegates exact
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
  static const String cbuProviderId = cbu.cbuProviderId;

  /// User-facing provider label.
  static const String cbuProviderLabel = cbu.cbuProviderLabel;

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
  ) async =>
      cbu.parseCbuSnapshots(await _fetchRawJson(), engine, _clock().toUtc());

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
}
