import 'dart:async';

import 'package:nexus_pig/features/exchange/data/cbu_quotes.dart' as cbu;
import 'package:nexus_pig/features/exchange/domain/exchange_rate_provider.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';

import 'web_storage_bridge_stub.dart'
    if (dart.library.js_interop) 'web_storage_bridge_web.dart';

/// Browser exchange-rate provider backed by the fixed-purpose Netlify Function
/// `/api/cbu-rates` (which queries `https://cbu.uz/en/arkhiv-kursov-valyut/json/`
/// server-side and returns validated official quotes).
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
  String get providerId => cbu.cbuProviderId;

  @override
  String get providerLabel => cbu.cbuProviderLabel;

  @override
  Future<List<ExchangeRateSnapshot>> fetchAllPairs(
    SavingsCalculationEngine engine,
  ) async =>
      cbu.parseCbuSnapshots(await _fetchRawJson(), engine, _clock().toUtc());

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
}
