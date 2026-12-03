import 'dart:convert';

import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/platform/platform_int.dart';

import 'package:flutter/services.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_cache.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/future_me/domain/future_me_letter.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/domain/goal_lifecycle.dart';
import 'package:nexus_pig/features/goals/domain/goal_repository.dart';
import 'package:nexus_pig/features/history/domain/history_models.dart';
import 'package:nexus_pig/features/history/domain/history_repository.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/planner/domain/savings_plan.dart';
import 'package:nexus_pig/features/planner/domain/savings_plan_repository.dart';
import 'package:nexus_pig/features/savings/domain/savings_transaction.dart';
import 'package:nexus_pig/features/savings/domain/transactions_repository.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/features/settings/domain/app_settings.dart';
import 'package:nexus_pig/features/settings/domain/data_export_port.dart';
import 'package:nexus_pig/features/web/web_savings_planner_engine.dart';
import 'package:nexus_pig/src/rust/api/history.dart';
import 'package:nexus_pig/src/rust/api/planner.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

import 'web_storage_bridge_stub.dart'
    if (dart.library.js_interop) 'web_storage_bridge_web.dart';

class _StoredSavingsPlan {
  const _StoredSavingsPlan({
    required this.plan,
    required this.baselineTransactionId,
  });

  final SavedSavingsPlan plan;
  final String? baselineTransactionId;
}

/// Atomic browser-local IndexedDB store (`nexus_pig_db`) with safe idempotent
/// migration from legacy `localStorage` (`nexus_pig_store_v1`).
class WebLocalStore {
  WebLocalStore({PlatformWebStorage? storage})
    : _storage = storage ?? PlatformWebStorage() {
    _loadLegacySyncForTests();
  }

  WebLocalStore._empty(this._storage);

  static const String storageKey = 'nexus_pig_store_v1';
  static const int schemaVersion = 1;

  final PlatformWebStorage _storage;

  /// The underlying browser storage driver (shared with the goal image store).
  PlatformWebStorage get storageDriver => _storage;

  final List<SavingsGoal> _goals = <SavingsGoal>[];
  final List<SavingsTransaction> _transactions = <SavingsTransaction>[];
  final List<_StoredSavingsPlan> _savingsPlans = <_StoredSavingsPlan>[];
  final Map<String, FutureMeLetter> _letters = <String, FutureMeLetter>{};
  final List<ExchangeRateSnapshot> _rates = <ExchangeRateSnapshot>[];
  final Map<String, String> _settings = <String, String>{};
  bool _migrationComplete = false;
  int? _migratedAtMs;

  /// Opens IndexedDB, runs safe idempotent migration from `localStorage` if
  /// needed (preserving the original `localStorage` backup), and hydrates state.
  static Future<WebLocalStore> open({PlatformWebStorage? storage}) async {
    final driver = storage ?? PlatformWebStorage();
    await driver.open();
    final store = WebLocalStore._empty(driver);
    await store._initializeAsync();
    return store;
  }

  Future<void> _initializeAsync() async {
    final stores = await _storage.readAllStores();
    final metaRows = stores['meta'] ?? const <Map<String, Object?>>[];
    for (final row in metaRows) {
      if (row['key'] == 'migration_v1_complete' && row['value'] == true) {
        _migrationComplete = true;
      }
      if (row['key'] == 'migrated_at_ms' && row['value'] is num) {
        _migratedAtMs = (row['value'] as num).toInt();
      }
    }

    if (_migrationComplete) {
      _hydrateFromIndexedDb(stores);
      return;
    }

    final legacyRaw = _storage.getItem(storageKey);
    if (legacyRaw != null && legacyRaw.trim().isNotEmpty) {
      // Strictly validate legacy JSON before touching IndexedDB.
      _parseAndValidateLegacyPayload(legacyRaw);
      final expectedCounts = <String, int>{
        'goals': _goals.length,
        'transactions': _transactions.length,
        'savings_plans': _savingsPlans.length,
        'future_me_letters': _letters.length,
        'exchange_rates': _rates.length,
        'settings': _settings.length,
      };

      // Write data stores first (without marking migration complete yet) and
      // verify counts inside IndexedDB before committing migration_v1_complete.
      await _storage.writeAllStores(
        _serializeStores(includeMigrationMeta: false),
        isMigration: true,
      );
      final actualCounts = await _storage.readStoreCounts();
      for (final entry in expectedCounts.entries) {
        if ((actualCounts[entry.key] ?? -1) != entry.value) {
          throw WebStorageMigrationException(
            'Verification count mismatch for ${entry.key}: '
            'expected ${entry.value}, got ${actualCounts[entry.key]}.',
          );
        }
      }

      _migrationComplete = true;
      _migratedAtMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      await _storage.writeAllStores(
        _serializeStores(includeMigrationMeta: true),
        isMigration: false,
      );
      // Keep original localStorage `nexus_pig_store_v1` untouched as backup.
      return;
    }

    _hydrateFromIndexedDb(stores);
    _migrationComplete = true;
    await _storage.writeAllStores(_serializeStores(includeMigrationMeta: true));
  }

  void _loadLegacySyncForTests() {
    final raw = _storage.getItem(storageKey);
    if (raw == null || raw.trim().isEmpty) return;
    try {
      _parseAndValidateLegacyPayload(raw);
    } catch (_) {
      // Never crash sync test constructor on malformed storage.
    }
  }

  void _parseAndValidateLegacyPayload(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException catch (error) {
      throw WebStorageMigrationException(
        'Legacy localStorage JSON is malformed: ${error.message}',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const WebStorageMigrationException(
        'Legacy localStorage root must be a JSON object.',
      );
    }

    final goals = <SavingsGoal>[];
    final transactions = <SavingsTransaction>[];
    final plans = <_StoredSavingsPlan>[];
    final letters = <String, FutureMeLetter>{};
    final rates = <ExchangeRateSnapshot>[];
    final settings = <String, String>{};

    try {
      final lettersJson = decoded['future_me_letters'];
      if (lettersJson != null) {
        if (lettersJson is! Map<String, dynamic>) {
          throw const WebStorageMigrationException(
            'Invalid future_me_letters structure.',
          );
        }
        lettersJson.forEach((goalId, value) {
          if (value is! Map<String, dynamic>) {
            throw const WebStorageMigrationException('Invalid letter entry.');
          }
          letters[goalId] = _letterFromJson(value);
        });
      }

      final goalsJson = decoded['goals'];
      if (goalsJson != null) {
        if (goalsJson is! List) {
          throw const WebStorageMigrationException('Invalid goals list.');
        }
        for (final item in goalsJson) {
          if (item is! Map<String, dynamic>) {
            throw const WebStorageMigrationException('Invalid goal entry.');
          }
          final letter = letters[item['id'] as String];
          goals.add(_goalFromJson(item, letter: letter));
        }
      }

      final txJson = decoded['transactions'];
      if (txJson != null) {
        if (txJson is! List) {
          throw const WebStorageMigrationException(
            'Invalid transactions list.',
          );
        }
        for (final item in txJson) {
          if (item is! Map<String, dynamic>) {
            throw const WebStorageMigrationException('Invalid tx entry.');
          }
          transactions.add(_txFromJson(item));
        }
      }

      final plansJson = decoded['savings_plans'];
      if (plansJson != null) {
        if (plansJson is! List) {
          throw const WebStorageMigrationException(
            'Invalid savings_plans list.',
          );
        }
        for (final item in plansJson) {
          if (item is! Map<String, dynamic>) {
            throw const WebStorageMigrationException('Invalid plan entry.');
          }
          plans.add(_planFromJson(item));
        }
      }

      final ratesJson = decoded['exchange_rates'];
      if (ratesJson != null) {
        if (ratesJson is! List) {
          throw const WebStorageMigrationException(
            'Invalid exchange_rates list.',
          );
        }
        for (final item in ratesJson) {
          if (item is! Map<String, dynamic>) {
            throw const WebStorageMigrationException('Invalid rate entry.');
          }
          rates.add(_rateFromJson(item));
        }
      }

      final settingsJson = decoded['settings'];
      if (settingsJson != null) {
        if (settingsJson is! Map<String, dynamic>) {
          throw const WebStorageMigrationException('Invalid settings map.');
        }
        settingsJson.forEach((k, v) {
          if (v is String) settings[k] = v;
        });
      }
    } on WebStorageMigrationException {
      rethrow;
    } catch (error) {
      throw WebStorageMigrationException(
        'Legacy localStorage validation failed: $error',
      );
    }

    _goals
      ..clear()
      ..addAll(goals);
    _transactions
      ..clear()
      ..addAll(transactions);
    _savingsPlans
      ..clear()
      ..addAll(plans);
    _letters
      ..clear()
      ..addAll(letters);
    _rates
      ..clear()
      ..addAll(rates);
    _settings
      ..clear()
      ..addAll(settings);
  }

  void _hydrateFromIndexedDb(Map<String, List<Map<String, Object?>>> stores) {
    _goals.clear();
    _transactions.clear();
    _savingsPlans.clear();
    _letters.clear();
    _rates.clear();
    _settings.clear();

    for (final row
        in stores['future_me_letters'] ?? const <Map<String, Object?>>[]) {
      final goalId = row['goal_id'] as String?;
      if (goalId != null) {
        _letters[goalId] = _letterFromJson(Map<String, dynamic>.from(row));
      }
    }
    for (final row in stores['goals'] ?? const <Map<String, Object?>>[]) {
      final id = row['id'] as String;
      _goals.add(
        _goalFromJson(Map<String, dynamic>.from(row), letter: _letters[id]),
      );
    }
    for (final row
        in stores['transactions'] ?? const <Map<String, Object?>>[]) {
      _transactions.add(_txFromJson(Map<String, dynamic>.from(row)));
    }
    for (final row
        in stores['savings_plans'] ?? const <Map<String, Object?>>[]) {
      _savingsPlans.add(_planFromJson(Map<String, dynamic>.from(row)));
    }
    for (final row
        in stores['exchange_rates'] ?? const <Map<String, Object?>>[]) {
      _rates.add(_rateFromJson(Map<String, dynamic>.from(row)));
    }
    for (final row in stores['settings'] ?? const <Map<String, Object?>>[]) {
      final key = row['key'];
      final value = row['value'];
      if (key is String && value is String) {
        _settings[key] = value;
      }
    }
  }

  Map<String, List<Map<String, Object?>>> _serializeStores({
    required bool includeMigrationMeta,
  }) => <String, List<Map<String, Object?>>>{
    'goals': _goals.map(_goalToJson).toList(growable: false),
    'transactions': _transactions.map(_txToJson).toList(growable: false),
    'savings_plans': _savingsPlans
        .map((p) => _planToJson(p.plan, p.baselineTransactionId))
        .toList(growable: false),
    'future_me_letters': <Map<String, Object?>>[
      for (final entry in _letters.entries)
        <String, Object?>{'goal_id': entry.key, ..._letterToJson(entry.value)},
    ],
    'exchange_rates': _rates.map(_rateToJson).toList(growable: false),
    'settings': <Map<String, Object?>>[
      for (final entry in _settings.entries)
        <String, Object?>{'key': entry.key, 'value': entry.value},
    ],
    'meta': <Map<String, Object?>>[
      <String, Object?>{'key': 'schema_version', 'value': schemaVersion},
      if (includeMigrationMeta)
        <String, Object?>{
          'key': 'migration_v1_complete',
          'value': _migrationComplete,
        },
      if (includeMigrationMeta && _migratedAtMs != null)
        <String, Object?>{'key': 'migrated_at_ms', 'value': _migratedAtMs},
    ],
  };

  /// Runs [action] and atomically persists to IndexedDB; restores in-memory
  /// state if persistence fails so memory never diverges from storage.
  Future<T> _runAtomic<T>(T Function() action) async {
    final prevGoals = List<SavingsGoal>.from(_goals);
    final prevTransactions = List<SavingsTransaction>.from(_transactions);
    final prevPlans = List<_StoredSavingsPlan>.from(_savingsPlans);
    final prevLetters = Map<String, FutureMeLetter>.from(_letters);
    final prevRates = List<ExchangeRateSnapshot>.from(_rates);
    final prevSettings = Map<String, String>.from(_settings);

    try {
      final result = action();
      await _commit();
      return result;
    } catch (_) {
      _goals
        ..clear()
        ..addAll(prevGoals);
      _transactions
        ..clear()
        ..addAll(prevTransactions);
      _savingsPlans
        ..clear()
        ..addAll(prevPlans);
      _letters
        ..clear()
        ..addAll(prevLetters);
      _rates
        ..clear()
        ..addAll(prevRates);
      _settings
        ..clear()
        ..addAll(prevSettings);
      rethrow;
    }
  }

  Future<void> _commit() async {
    await _storage.writeAllStores(_serializeStores(includeMigrationMeta: true));
  }

  static Map<String, Object?> _goalToJson(SavingsGoal g) => <String, Object?>{
    'id': g.id,
    'name': g.name,
    'target_minor': g.targetMinor.toString(),
    'saved_minor': g.savedMinor.toString(),
    'currency': currencyDtoToDbCode(g.currency),
    'deadline_iso': SavingsGoal.formatDeadlineIso(g.deadline),
    'image_ref': g.imagePath,
    'is_featured': g.isFeatured,
    'created_at_ms': g.createdAt.millisecondsSinceEpoch,
    'updated_at_ms': g.updatedAt.millisecondsSinceEpoch,
  };

  SavingsGoal _goalFromJson(Map<String, dynamic> j, {FutureMeLetter? letter}) {
    final id = j['id'] as String;
    final resolvedLetter = letter ?? _letters[id];
    return SavingsGoal(
      id: id,
      name: j['name'] as String,
      targetMinor: int.parse(j['target_minor'].toString()),
      savedMinor: int.parse(j['saved_minor'].toString()),
      currency: currencyDtoFromDbCode(j['currency'] as String),
      deadline: SavingsGoal.parseDeadlineIso(j['deadline_iso'] as String?),
      imagePath: j['image_ref'] as String?,
      futureMe: resolvedLetter == null
          ? null
          : (
              createdAt: resolvedLetter.createdAt,
              revealedAt: resolvedLetter.revealedAt,
            ),
      isFeatured: j['is_featured'] == true,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (j['created_at_ms'] as num).toInt(),
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        (j['updated_at_ms'] as num).toInt(),
        isUtc: true,
      ),
    );
  }

  static Map<String, Object?> _txToJson(SavingsTransaction t) =>
      <String, Object?>{
        'id': t.id,
        'goal_id': t.goalId,
        'kind': transactionKindToDbCode(t.kind),
        'amount_minor': t.amountMinor.toString(),
        'currency': currencyDtoToDbCode(t.currency),
        'note': t.note,
        'created_at_ms': t.createdAt.millisecondsSinceEpoch,
        'reversed_transaction_id': t.reversedTransactionId,
        'idempotency_key': t.idempotencyKey,
        'original_amount_minor': t.originalAmountMinor?.toString(),
        'original_currency': t.originalCurrency == null
            ? null
            : currencyDtoToDbCode(t.originalCurrency!),
        'rate_numerator': t.rateNumerator?.toString(),
        'rate_denominator': t.rateDenominator?.toString(),
        'rate_display': t.rateDisplay,
        'rate_provider': t.rateProvider,
        'rate_effective_at_ms': t.rateEffectiveAt?.millisecondsSinceEpoch,
        'rate_retrieved_at_ms': t.rateRetrievedAt?.millisecondsSinceEpoch,
      };

  static SavingsTransaction _txFromJson(Map<String, dynamic> j) {
    final rawOrigCurr = j['original_currency'] as String?;
    final rawOrigMinor = j['original_amount_minor']?.toString();
    final rawNum = j['rate_numerator']?.toString();
    final rawDen = j['rate_denominator']?.toString();
    final rawEff = j['rate_effective_at_ms'] as num?;
    final rawRet = j['rate_retrieved_at_ms'] as num?;
    return SavingsTransaction(
      id: j['id'] as String,
      goalId: j['goal_id'] as String,
      kind: transactionKindFromDbCode(j['kind'] as String),
      amountMinor: int.parse(j['amount_minor'].toString()),
      currency: currencyDtoFromDbCode(j['currency'] as String),
      note: j['note'] as String?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (j['created_at_ms'] as num).toInt(),
        isUtc: true,
      ),
      reversedTransactionId: j['reversed_transaction_id'] as String?,
      idempotencyKey: j['idempotency_key'] as String?,
      originalAmountMinor: rawOrigMinor == null
          ? null
          : int.parse(rawOrigMinor),
      originalCurrency: rawOrigCurr == null
          ? null
          : currencyDtoFromDbCode(rawOrigCurr),
      rateNumerator: rawNum == null ? null : int.parse(rawNum),
      rateDenominator: rawDen == null ? null : int.parse(rawDen),
      rateDisplay: j['rate_display'] as String?,
      rateProvider: j['rate_provider'] as String?,
      rateEffectiveAt: rawEff == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(rawEff.toInt(), isUtc: true),
      rateRetrievedAt: rawRet == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(rawRet.toInt(), isUtc: true),
    );
  }

  static Map<String, Object?> _letterToJson(FutureMeLetter l) =>
      <String, Object?>{
        'body': l.body,
        'created_at_ms': l.createdAt.millisecondsSinceEpoch,
        'updated_at_ms': l.updatedAt.millisecondsSinceEpoch,
        'revealed_at_ms': l.revealedAt?.millisecondsSinceEpoch,
      };

  static FutureMeLetter _letterFromJson(Map<String, dynamic> j) =>
      FutureMeLetter(
        body: j['body'] as String,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (j['created_at_ms'] as num).toInt(),
          isUtc: true,
        ),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          (j['updated_at_ms'] as num).toInt(),
          isUtc: true,
        ),
        revealedAt: j['revealed_at_ms'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                (j['revealed_at_ms'] as num).toInt(),
                isUtc: true,
              ),
      );

  static Map<String, Object?> _rateToJson(
    ExchangeRateSnapshot s,
  ) => <String, Object?>{
    'pair_key':
        '${currencyDtoToDbCode(s.sourceCurrency)}->${currencyDtoToDbCode(s.targetCurrency)}',
    'source': currencyDtoToDbCode(s.sourceCurrency),
    'target': currencyDtoToDbCode(s.targetCurrency),
    'num': s.rateNumerator.toString(),
    'den': s.rateDenominator.toString(),
    'display': s.rateDisplay,
    'provider_id': s.providerId,
    'provider_label': s.providerLabel,
    'is_official': s.isOfficial,
    'is_test_fixture': s.isTestFixture,
    'effective_at_ms': s.effectiveAt.millisecondsSinceEpoch,
    'retrieved_at_ms': s.retrievedAt.millisecondsSinceEpoch,
  };

  static ExchangeRateSnapshot _rateFromJson(Map<String, dynamic> j) =>
      ExchangeRateSnapshot(
        sourceCurrency: currencyDtoFromDbCode(j['source'] as String),
        targetCurrency: currencyDtoFromDbCode(j['target'] as String),
        rateNumerator: int.parse(j['num'].toString()),
        rateDenominator: int.parse(j['den'].toString()),
        rateDisplay: j['display'] as String,
        providerId: j['provider_id'] as String,
        providerLabel: j['provider_label'] as String,
        isOfficial: j['is_official'] == true,
        isTestFixture: j['is_test_fixture'] == true,
        effectiveAt: DateTime.fromMillisecondsSinceEpoch(
          (j['effective_at_ms'] as num).toInt(),
          isUtc: true,
        ),
        retrievedAt: DateTime.fromMillisecondsSinceEpoch(
          (j['retrieved_at_ms'] as num).toInt(),
          isUtc: true,
        ),
      );

  static Map<String, Object?> _planToJson(
    SavedSavingsPlan p,
    String? baselineTransactionId,
  ) => <String, Object?>{
    'id': p.id,
    'goal_id': p.goalId,
    'revision': p.revision,
    'created_at_ms': p.createdAt.millisecondsSinceEpoch,
    'baseline_date_iso': SavingsGoal.formatDeadlineIso(p.baselineDate),
    'baseline_target_minor': p.baselineTargetMinor.toString(),
    'baseline_saved_minor': p.baselineSavedMinor.toString(),
    'currency': currencyDtoToDbCode(p.currency),
    'start_date_iso': SavingsGoal.formatDeadlineIso(p.startDate),
    'deadline_iso': SavingsGoal.formatDeadlineIso(p.deadline),
    'frequency': p.frequency.name,
    'schedule_version': 1,
    'original_regular_minor': p.originalRegularMinor.toString(),
    'follows_goal_deadline': p.followsGoalDeadline,
    'baseline_transaction_id': baselineTransactionId,
  };

  static _StoredSavingsPlan _planFromJson(Map<String, dynamic> j) {
    final freqName = j['frequency'] as String;
    final frequency = PlannerFrequencyDto.values.firstWhere(
      (f) => f.name == freqName,
    );
    return _StoredSavingsPlan(
      plan: SavedSavingsPlan(
        id: j['id'] as String,
        goalId: j['goal_id'] as String,
        revision: (j['revision'] as num).toInt(),
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (j['created_at_ms'] as num).toInt(),
          isUtc: true,
        ),
        baselineDate: SavingsGoal.parseDeadlineIso(
          j['baseline_date_iso'] as String,
        )!,
        baselineTargetMinor: int.parse(j['baseline_target_minor'].toString()),
        baselineSavedMinor: int.parse(j['baseline_saved_minor'].toString()),
        currency: currencyDtoFromDbCode(j['currency'] as String),
        startDate: SavingsGoal.parseDeadlineIso(j['start_date_iso'] as String)!,
        deadline: SavingsGoal.parseDeadlineIso(j['deadline_iso'] as String)!,
        frequency: frequency,
        originalRegularMinor: int.parse(j['original_regular_minor'].toString()),
        followsGoalDeadline:
            j['follows_goal_deadline'] == true ||
            j['follows_goal_deadline'] == 1,
      ),
      baselineTransactionId: j['baseline_transaction_id'] as String?,
    );
  }

  SavingsGoal _hydrateLetterMeta(SavingsGoal g) {
    final letter = _letters[g.id];
    return SavingsGoal(
      id: g.id,
      name: g.name,
      targetMinor: g.targetMinor,
      savedMinor: g.savedMinor,
      currency: g.currency,
      deadline: g.deadline,
      imagePath: g.imagePath,
      futureMe: letter == null
          ? null
          : (createdAt: letter.createdAt, revealedAt: letter.revealedAt),
      isFeatured: g.isFeatured,
      createdAt: g.createdAt,
      updatedAt: g.updatedAt,
    );
  }
}

class WebGoalsRepository implements FutureMeGoalsRepository {
  WebGoalsRepository(this._store);

  final WebLocalStore _store;

  @override
  Future<List<SavingsGoal>> listGoals() async {
    final sorted = _store._goals.map(_store._hydrateLetterMeta).toList()
      ..sort((a, b) {
        if (a.isFeatured != b.isFeatured) return a.isFeatured ? -1 : 1;
        final upd = b.updatedAt.compareTo(a.updatedAt);
        if (upd != 0) return upd;
        return b.createdAt.compareTo(a.createdAt);
      });
    return List<SavingsGoal>.unmodifiable(sorted);
  }

  @override
  Future<SavingsGoal?> getGoalById(String id) async {
    for (final g in _store._goals) {
      if (g.id == id) return _store._hydrateLetterMeta(g);
    }
    return null;
  }

  @override
  Future<SavingsGoal> createGoal(SavingsGoal goal) => _create(goal, null);

  @override
  Future<SavingsGoal> createGoalWithLetter(
    SavingsGoal goal,
    FutureMeEdit edit,
  ) => _create(goal, edit);

  Future<SavingsGoal> _create(SavingsGoal goal, FutureMeEdit? edit) async {
    final hasActiveFeatured = _store._goals.any(
      (g) => g.isFeatured && g.isActive,
    );
    final shouldBeFeatured =
        goal.isActive && (goal.isFeatured || !hasActiveFeatured);
    if (shouldBeFeatured) {
      for (var i = 0; i < _store._goals.length; i++) {
        _store._goals[i] = _store._goals[i].copyWith(isFeatured: false);
      }
    }
    final stored = goal.copyWith(isFeatured: shouldBeFeatured);
    return _store._runAtomic(() {
      _store._goals.add(stored);
      if (edit != null) _applyLetterEdit(stored, edit, stored.createdAt);
      return _store._hydrateLetterMeta(stored);
    });
  }

  @override
  Future<SavingsGoal> updateGoal(SavingsGoal goal) => _update(goal, null);

  @override
  Future<SavingsGoal> updateGoalWithLetter(
    SavingsGoal goal,
    FutureMeEdit edit,
  ) => _update(goal, edit);

  Future<SavingsGoal> _update(SavingsGoal goal, FutureMeEdit? edit) async {
    final idx = _store._goals.indexWhere((g) => g.id == goal.id);
    if (idx == -1) throw StateError('Цель "${goal.id}" не найдена.');
    final existing = _store._hydrateLetterMeta(_store._goals[idx]);
    if (existing.currency != goal.currency) {
      final hasTx =
          existing.savedMinor > 0 ||
          _store._transactions.any((t) => t.goalId == goal.id);
      if (hasTx) {
        throw const GoalValidationException(
          'Нельзя изменить валюту цели с операциями.',
        );
      }
    }
    if (edit != null) _applyLetterEdit(existing, edit, goal.updatedAt);

    final willBeCompleted = existing.savedMinor >= goal.targetMinor;
    final desiredFeatured = !willBeCompleted && goal.isFeatured;
    if (desiredFeatured) {
      for (var i = 0; i < _store._goals.length; i++) {
        if (i != idx && _store._goals[i].isFeatured) {
          _store._goals[i] = _store._goals[i].copyWith(isFeatured: false);
        }
      }
    }
    _store._goals[idx] = goal.copyWith(
      savedMinor: existing.savedMinor,
      isFeatured: desiredFeatured,
    );
    if (!desiredFeatured) {
      await reconcileFeaturedGoal(today: goal.updatedAt);
    } else {
      await _store._commit();
    }
    return _store._hydrateLetterMeta(_store._goals[idx]);
  }

  void _applyLetterEdit(SavingsGoal existing, FutureMeEdit edit, DateTime now) {
    if (existing.canOpenFutureMe) {
      throw const GoalValidationException(
        'Это письмо уже можно открыть. Оно сохраняется в исходном виде.',
      );
    }
    final body = edit.body;
    if (body == null) {
      _store._letters.remove(existing.id);
      return;
    }
    final prev = _store._letters[existing.id];
    _store._letters[existing.id] = FutureMeLetter(
      body: body,
      createdAt: prev?.createdAt ?? now.toUtc(),
      updatedAt: now.toUtc(),
    );
  }

  @override
  Future<void> deleteGoal(String id, {DateTime? today}) async {
    final idx = _store._goals.indexWhere((g) => g.id == id);
    if (idx == -1) return;
    return _store._runAtomic(() {
      final wasFeatured = _store._goals[idx].isFeatured;
      _store._goals.removeAt(idx);
      _store._transactions.removeWhere((t) => t.goalId == id);
      _store._savingsPlans.removeWhere((p) => p.plan.goalId == id);
      _store._letters.remove(id);
      if (wasFeatured) {
        final targetId = GoalLifecycle.resolveFeaturedGoalId(
          _store._goals,
          today: today ?? DateTime.now(),
        );
        for (var i = 0; i < _store._goals.length; i++) {
          final shouldFeature =
              targetId != null && _store._goals[i].id == targetId;
          if (_store._goals[i].isFeatured != shouldFeature) {
            _store._goals[i] = _store._goals[i].copyWith(
              isFeatured: shouldFeature,
            );
          }
        }
      }
    });
  }

  @override
  Future<void> setFeaturedGoal(String id) async {
    final target = await getGoalById(id);
    if (target == null) throw StateError('Цель "$id" не найдена.');
    if (target.isCompleted) {
      throw const GoalValidationException(
        'Выполненную цель нельзя закрепить на Главной.',
      );
    }
    await _store._runAtomic(() {
      for (var i = 0; i < _store._goals.length; i++) {
        _store._goals[i] = _store._goals[i].copyWith(
          isFeatured: _store._goals[i].id == id,
        );
      }
    });
  }

  @override
  Future<String?> reconcileFeaturedGoal({
    required DateTime today,
    String? holdFeaturedGoalId,
  }) async {
    final targetId = GoalLifecycle.resolveFeaturedGoalId(
      _store._goals,
      today: today,
      holdFeaturedGoalId: holdFeaturedGoalId,
    );
    return _store._runAtomic(() {
      for (var i = 0; i < _store._goals.length; i++) {
        final shouldFeature =
            targetId != null && _store._goals[i].id == targetId;
        if (_store._goals[i].isFeatured != shouldFeature) {
          _store._goals[i] = _store._goals[i].copyWith(
            isFeatured: shouldFeature,
          );
        }
      }
      return targetId;
    });
  }

  @override
  Future<int> countImageReferences(String managedImageRef) async =>
      _store._goals.where((g) => g.imagePath == managedImageRef).length;

  @override
  Future<FutureMeLetter?> readLetterForEditing(String goalId) async {
    final g = await getGoalById(goalId);
    if (g == null || g.canOpenFutureMe) return null;
    return _store._letters[goalId];
  }

  @override
  Future<FutureMeLetter?> revealLetter(String goalId, DateTime now) async {
    final g = await getGoalById(goalId);
    if (g == null || !g.canOpenFutureMe) return null;
    final current = _store._letters[goalId];
    if (current == null) return null;
    if (current.revealedAt == null) {
      await _store._runAtomic(() {
        _store._letters[goalId] = FutureMeLetter(
          body: current.body,
          createdAt: current.createdAt,
          updatedAt: current.updatedAt,
          revealedAt: now.toUtc(),
        );
      });
    }
    return _store._letters[goalId];
  }

  @override
  Future<void> close() async {}
}

class WebTransactionsRepository implements TransactionsRepository {
  WebTransactionsRepository(this._store);

  final WebLocalStore _store;

  @override
  Future<List<SavingsTransaction>> listRecentForGoal(
    String goalId, {
    int limit = 20,
  }) async {
    final matching = _store._transactions
        .where((t) => t.goalId == goalId)
        .toList(growable: false)
        .reversed
        .take(limit)
        .toList(growable: false);
    return List<SavingsTransaction>.unmodifiable(matching);
  }

  @override
  Future<List<SavingsTransaction>> listChronologicalForGoal(
    String goalId,
  ) async {
    return List<SavingsTransaction>.unmodifiable(
      _store._transactions.where((t) => t.goalId == goalId),
    );
  }

  @override
  Future<TransactionCommitResult> recordTransaction({
    required String goalId,
    required TransactionKindDto kind,
    required String rawAmount,
    required CurrencyDto requestedCurrency,
    String? rawNote,
    required String idempotencyKey,
    required SavingsCalculationEngine engine,
    DateTime? timestamp,
  }) async {
    final idx = _store._goals.indexWhere((g) => g.id == goalId);
    if (idx == -1) throw StateError('Цель "$goalId" не найдена.');
    final goal = _store._hydrateLetterMeta(_store._goals[idx]);

    for (final existing in _store._transactions) {
      if (existing.idempotencyKey == idempotencyKey) {
        final progress = engine.computeGoalProgress(
          savedMinor: goal.savedMinor,
          targetMinor: goal.targetMinor,
          currency: goal.currency,
        );
        return TransactionCommitResult(
          transaction: existing,
          updatedGoal: goal,
          progress: progress,
          wasDuplicate: true,
        );
      }
    }

    final ledger = await listChronologicalForGoal(goalId);
    final prevProgress = engine.replayGoalLedger(
      goalId: goalId,
      targetMinor: goal.targetMinor,
      goalCurrency: goal.currency,
      entries: ledger.map((e) => e.toLedgerEntryDto()).toList(growable: false),
    );

    final validated = engine.validateTransaction(
      rawAmount: rawAmount,
      kind: kind,
      goalCurrency: goal.currency,
      requestedCurrency: requestedCurrency,
      currentSavedMinor: prevProgress.savedMinor.toInt(),
      targetMinor: goal.targetMinor,
      rawNote: rawNote,
    );

    final committedAt = _monotonicStamp(goalId, timestamp ?? DateTime.now());
    final tx = SavingsTransaction(
      id: SavingsGoal.generateId(),
      goalId: goalId,
      kind: validated.kind,
      amountMinor: validated.amountMinor.toInt(),
      currency: validated.currency,
      note: validated.normalizedNote,
      createdAt: committedAt,
      idempotencyKey: idempotencyKey,
    );
    final updated = goal.copyWith(
      savedMinor: validated.resultingProgress.savedMinor.toInt(),
      updatedAt: committedAt,
    );
    await _store._runAtomic(() {
      _store._transactions.add(tx);
      _store._goals[idx] = updated;
    });

    return TransactionCommitResult(
      transaction: tx,
      updatedGoal: updated,
      progress: validated.resultingProgress,
      previousProgress: prevProgress,
      wasDuplicate: false,
    );
  }

  @override
  Future<TransactionCommitResult> recordCrossCurrencyDeposit({
    required String goalId,
    required String rawAmount,
    required CurrencyDto originalCurrency,
    required ExchangeRateSnapshot rateSnapshot,
    String? rawNote,
    required String idempotencyKey,
    required SavingsCalculationEngine engine,
    DateTime? timestamp,
  }) => recordCrossCurrencyTransaction(
    kind: TransactionKindDto.deposit,
    goalId: goalId,
    rawAmount: rawAmount,
    originalCurrency: originalCurrency,
    rateSnapshot: rateSnapshot,
    rawNote: rawNote,
    idempotencyKey: idempotencyKey,
    engine: engine,
    timestamp: timestamp,
  );

  @override
  Future<TransactionCommitResult> recordCrossCurrencyTransaction({
    required TransactionKindDto kind,
    required String goalId,
    required String rawAmount,
    required CurrencyDto originalCurrency,
    required ExchangeRateSnapshot rateSnapshot,
    String? rawNote,
    required String idempotencyKey,
    required SavingsCalculationEngine engine,
    DateTime? timestamp,
  }) async {
    final idx = _store._goals.indexWhere((g) => g.id == goalId);
    if (idx == -1) throw StateError('Цель "$goalId" не найдена.');
    final goal = _store._hydrateLetterMeta(_store._goals[idx]);

    for (final existing in _store._transactions) {
      if (existing.idempotencyKey == idempotencyKey) {
        final progress = engine.computeGoalProgress(
          savedMinor: goal.savedMinor,
          targetMinor: goal.targetMinor,
          currency: goal.currency,
        );
        return TransactionCommitResult(
          transaction: existing,
          updatedGoal: goal,
          progress: progress,
          wasDuplicate: true,
        );
      }
    }

    final ledger = await listChronologicalForGoal(goalId);
    final prevProgress = engine.replayGoalLedger(
      goalId: goalId,
      targetMinor: goal.targetMinor,
      goalCurrency: goal.currency,
      entries: ledger.map((e) => e.toLedgerEntryDto()).toList(growable: false),
    );

    final validated = engine.validateCrossCurrencyTransaction(
      kind: kind,
      rawAmount: rawAmount,
      originalCurrency: originalCurrency,
      goalCurrency: goal.currency,
      currentSavedMinor: prevProgress.savedMinor.toInt(),
      targetMinor: goal.targetMinor,
      rateNumerator: rateSnapshot.rateNumerator,
      rateDenominator: rateSnapshot.rateDenominator,
      rawNote: rawNote,
    );

    final committedAt = _monotonicStamp(goalId, timestamp ?? DateTime.now());
    final isCross = originalCurrency != goal.currency;
    final tx = SavingsTransaction(
      id: SavingsGoal.generateId(),
      goalId: goalId,
      kind: kind,
      amountMinor: validated.convertedAmountMinor.toInt(),
      currency: goal.currency,
      note: validated.normalizedNote,
      createdAt: committedAt,
      idempotencyKey: idempotencyKey,
      originalAmountMinor: isCross
          ? validated.originalAmountMinor.toInt()
          : null,
      originalCurrency: isCross ? validated.originalCurrency : null,
      rateNumerator: isCross ? validated.rateNumerator.toInt() : null,
      rateDenominator: isCross ? validated.rateDenominator.toInt() : null,
      rateDisplay: isCross ? rateSnapshot.rateDisplay : null,
      rateProvider: isCross ? rateSnapshot.providerLabel : null,
      rateEffectiveAt: isCross ? rateSnapshot.effectiveAt : null,
      rateRetrievedAt: isCross ? rateSnapshot.retrievedAt : null,
    );
    final updated = goal.copyWith(
      savedMinor: validated.resultingProgress.savedMinor.toInt(),
      updatedAt: committedAt,
    );
    await _store._runAtomic(() {
      _store._transactions.add(tx);
      _store._goals[idx] = updated;
    });

    return TransactionCommitResult(
      transaction: tx,
      updatedGoal: updated,
      progress: validated.resultingProgress,
      previousProgress: prevProgress,
      wasDuplicate: false,
    );
  }

  @override
  Future<TransactionCommitResult> reverseTransaction({
    required String goalId,
    required String targetTransactionId,
    String? rawNote,
    required String idempotencyKey,
    required SavingsCalculationEngine engine,
    DateTime? timestamp,
  }) async {
    final idx = _store._goals.indexWhere((g) => g.id == goalId);
    if (idx == -1) throw StateError('Цель "$goalId" не найдена.');
    final goal = _store._hydrateLetterMeta(_store._goals[idx]);

    for (final existing in _store._transactions) {
      if (existing.idempotencyKey == idempotencyKey) {
        final progress = engine.computeGoalProgress(
          savedMinor: goal.savedMinor,
          targetMinor: goal.targetMinor,
          currency: goal.currency,
        );
        return TransactionCommitResult(
          transaction: existing,
          updatedGoal: goal,
          progress: progress,
          wasDuplicate: true,
        );
      }
    }

    final ledger = await listChronologicalForGoal(goalId);
    final plan = engine.planTransactionReversal(
      goalId: goalId,
      targetMinor: goal.targetMinor,
      goalCurrency: goal.currency,
      entries: ledger.map((e) => e.toLedgerEntryDto()).toList(growable: false),
      targetTransactionId: targetTransactionId,
    );

    SavingsTransaction? targetTx;
    for (final t in ledger) {
      if (t.id == plan.targetTransactionId) {
        targetTx = t;
        break;
      }
    }

    final committedAt = _monotonicStamp(goalId, timestamp ?? DateTime.now());
    final tx = SavingsTransaction(
      id: SavingsGoal.generateId(),
      goalId: goalId,
      kind: plan.reversalKind,
      amountMinor: plan.amountMinor.toInt(),
      currency: plan.currency,
      note: (rawNote == null || rawNote.trim().isEmpty)
          ? 'Исправление операции'
          : rawNote.trim(),
      createdAt: committedAt,
      reversedTransactionId: plan.targetTransactionId,
      idempotencyKey: idempotencyKey,
      originalAmountMinor: targetTx?.originalAmountMinor,
      originalCurrency: targetTx?.originalCurrency,
      rateNumerator: targetTx?.rateNumerator,
      rateDenominator: targetTx?.rateDenominator,
      rateDisplay: targetTx?.rateDisplay,
      rateProvider: targetTx?.rateProvider,
      rateEffectiveAt: targetTx?.rateEffectiveAt,
      rateRetrievedAt: targetTx?.rateRetrievedAt,
    );
    final updated = goal.copyWith(
      savedMinor: plan.resultingProgress.savedMinor.toInt(),
      updatedAt: committedAt,
    );
    await _store._runAtomic(() {
      _store._transactions.add(tx);
      _store._goals[idx] = updated;
    });

    return TransactionCommitResult(
      transaction: tx,
      updatedGoal: updated,
      progress: plan.resultingProgress,
      wasDuplicate: false,
    );
  }

  @override
  Future<void> reconcileGoalBalances(SavingsCalculationEngine engine) async {
    var changed = false;
    for (var i = 0; i < _store._goals.length; i++) {
      final g = _store._goals[i];
      final ledger = await listChronologicalForGoal(g.id);
      try {
        final progress = engine.replayGoalLedger(
          goalId: g.id,
          targetMinor: g.targetMinor,
          goalCurrency: g.currency,
          entries: ledger
              .map((e) => e.toLedgerEntryDto())
              .toList(growable: false),
        );
        if (progress.savedMinor != g.savedMinor) {
          _store._goals[i] = g.copyWith(
            savedMinor: progress.savedMinor.toInt(),
          );
          changed = true;
        }
      } on GoalValidationException {
        continue;
      }
    }
    if (changed) await _store._commit();
  }

  DateTime _monotonicStamp(String goalId, DateTime desired) {
    var latestMs = 0;
    for (final t in _store._transactions) {
      if (t.goalId == goalId && t.createdAt.millisecondsSinceEpoch > latestMs) {
        latestMs = t.createdAt.millisecondsSinceEpoch;
      }
    }
    final utcMs = desired.toUtc().millisecondsSinceEpoch;
    return DateTime.fromMillisecondsSinceEpoch(
      utcMs < latestMs ? latestMs : utcMs,
      isUtc: true,
    );
  }
}

class WebHistoryRepository implements HistoryRepository {
  WebHistoryRepository(this._store);

  final WebLocalStore _store;

  List<HistoryEntry> _matchingEntries(HistoryFilter filter) {
    final goalNames = <String, String>{
      for (final g in _store._goals) g.id: g.name,
    };
    final reversedBy = <String, String>{
      for (final t in _store._transactions)
        if (t.reversedTransactionId != null) t.reversedTransactionId!: t.id,
    };
    final q = filter.query.trim().toLowerCase();
    final fromMs = filter.from == null
        ? null
        : DateTime(
            filter.from!.year,
            filter.from!.month,
            filter.from!.day,
          ).millisecondsSinceEpoch;
    final toMs = filter.to == null
        ? null
        : DateTime(
            filter.to!.year,
            filter.to!.month,
            filter.to!.day + 1,
          ).millisecondsSinceEpoch;

    final result = <HistoryEntry>[];
    for (var i = _store._transactions.length - 1; i >= 0; i--) {
      final tx = _store._transactions[i];
      final revById = reversedBy[tx.id];
      final isCorrection = tx.reversedTransactionId != null || revById != null;
      switch (filter.kind) {
        case HistoryKindFilter.all:
          break;
        case HistoryKindFilter.deposits:
          if (tx.kind != TransactionKindDto.deposit ||
              tx.reversedTransactionId != null) {
            continue;
          }
        case HistoryKindFilter.withdrawals:
          if (tx.kind != TransactionKindDto.withdrawal ||
              tx.reversedTransactionId != null) {
            continue;
          }
        case HistoryKindFilter.corrections:
          if (!isCorrection) continue;
      }
      if (filter.goalId != null && tx.goalId != filter.goalId) continue;
      final ms = tx.createdAt.millisecondsSinceEpoch;
      if (fromMs != null && ms < fromMs) continue;
      if (toMs != null && ms >= toMs) continue;
      final goalName = goalNames[tx.goalId] ?? 'Цель';
      if (q.isNotEmpty) {
        final note = (tx.note ?? '').toLowerCase();
        if (!note.contains(q) && !goalName.toLowerCase().contains(q)) continue;
      }
      result.add(
        HistoryEntry(
          transaction: tx,
          goalName: goalName,
          reversedById: revById,
        ),
      );
    }
    return result;
  }

  @override
  Future<HistoryPage> loadPage(
    HistoryFilter filter, {
    HistoryCursor? cursor,
    int pageSize = 30,
    bool Function()? isCurrent,
  }) async {
    final all = _matchingEntries(filter);
    final start = cursor == null ? 0 : cursor.rowId;
    final slice = all.skip(start).take(pageSize).toList(growable: false);
    final nextOffset = start + slice.length;
    final hasMore = nextOffset < all.length;
    return HistoryPage(
      entries: slice,
      nextCursor: hasMore
          ? HistoryCursor(
              slice.last.transaction.createdAt.millisecondsSinceEpoch,
              nextOffset,
            )
          : null,
      hasMore: hasMore,
    );
  }

  @override
  Future<List<CurrencyTotalsDto>> summarize(
    HistoryFilter filter, {
    bool Function()? isCurrent,
  }) async {
    final all = _matchingEntries(filter);
    final byCurrency = <CurrencyDto, _TotalsAccumulator>{};
    for (final entry in all) {
      final tx = entry.transaction;
      final acc = byCurrency.putIfAbsent(
        tx.currency,
        () => _TotalsAccumulator(tx.currency),
      );
      acc.count++;
      if (tx.reversedTransactionId == null && entry.reversedById == null) {
        final local = tx.createdAt.toLocal();
        final ym = local.year * 100 + local.month;
        if (tx.kind == TransactionKindDto.deposit) {
          acc.deposits += BigInt.from(tx.amountMinor);
          acc.addMonth(ym, deposit: tx.amountMinor, withdrawal: 0);
        } else {
          acc.withdrawals += BigInt.from(tx.amountMinor);
          acc.addMonth(ym, deposit: 0, withdrawal: tx.amountMinor);
        }
      }
    }
    return byCurrency.values.map((a) => a.build()).toList(growable: false);
  }

  @override
  Future<bool> hasAnyTransactions() async => _store._transactions.isNotEmpty;

  @override
  Future<HistoryEntry?> findEntry(String transactionId) async {
    for (final entry in _matchingEntries(const HistoryFilter())) {
      if (entry.transaction.id == transactionId) return entry;
    }
    return null;
  }
}

class _TotalsAccumulator {
  _TotalsAccumulator(this.currency);

  final CurrencyDto currency;
  BigInt deposits = BigInt.zero;
  BigInt withdrawals = BigInt.zero;
  int count = 0;
  final Map<int, (BigInt, BigInt)> _months = <int, (BigInt, BigInt)>{};

  void addMonth(int ym, {required int deposit, required int withdrawal}) {
    final prev = _months[ym] ?? (BigInt.zero, BigInt.zero);
    _months[ym] = (
      prev.$1 + BigInt.from(deposit),
      prev.$2 + BigInt.from(withdrawal),
    );
  }

  CurrencyTotalsDto build() {
    final sortedMonths = _months.keys.toList()..sort();
    final recentMonths = sortedMonths.length <= 6
        ? sortedMonths
        : sortedMonths.sublist(sortedMonths.length - 6);
    return CurrencyTotalsDto(
      currency: currency,
      depositsMinor: toPlatformInt64(deposits.toInt()),
      withdrawalsMinor: toPlatformInt64(withdrawals.toInt()),
      netMinor: toPlatformInt64((deposits - withdrawals).toInt()),
      count: count,
      months: recentMonths
          .map(
            (m) => MonthBucketDto(
              month: m,
              depositsMinor: toPlatformInt64(_months[m]!.$1.toInt()),
              withdrawalsMinor: toPlatformInt64(_months[m]!.$2.toInt()),
            ),
          )
          .toList(growable: false),
    );
  }
}

class WebSettingsRepository implements SettingsRepository {
  WebSettingsRepository(this._store);

  final WebLocalStore _store;

  @override
  Future<Map<String, String>> loadAll() async =>
      Map<String, String>.unmodifiable(_store._settings);

  @override
  Future<void> write(String key, String value) => writeAll({key: value});

  @override
  Future<void> writeAll(Map<String, String> values) async {
    await _store._runAtomic(() => _store._settings.addAll(values));
  }
}

class WebExchangeRateCache implements ExchangeRateCache {
  WebExchangeRateCache(this._store);

  final WebLocalStore _store;

  @override
  Future<List<ExchangeRateSnapshot>> loadAll() async =>
      List<ExchangeRateSnapshot>.unmodifiable(_store._rates);

  @override
  Future<ExchangeRateSnapshot?> getPair(
    CurrencyDto source,
    CurrencyDto target,
  ) async {
    for (final s in _store._rates) {
      if (s.sourceCurrency == source && s.targetCurrency == target) return s;
    }
    return null;
  }

  @override
  Future<void> saveAll(List<ExchangeRateSnapshot> snapshots) async {
    await _store._runAtomic(() {
      final byPair = {
        for (final rate in [..._store._rates, ...snapshots])
          (rate.sourceCurrency, rate.targetCurrency): rate,
      };
      _store._rates
        ..clear()
        ..addAll(byPair.values);
    });
  }
}

class WebExportService implements DataExportPort {
  WebExportService(this._store, {required this.appInfo});

  final WebLocalStore _store;
  final AppInfo appInfo;

  @override
  String suggestedFileName() {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'nexus-pig-export-${now.year}-${two(now.month)}-${two(now.day)}.json';
  }

  @override
  Future<Map<String, Object?>> buildDocument() async {
    final now = DateTime.now().toUtc().toIso8601String();
    return <String, Object?>{
      'format': 'nexus-pig-export',
      'schema_version': 2,
      'exported_at': now,
      'app': <String, Object?>{
        'name': 'NEXUS PIG',
        'version': appInfo.versionLabel,
        'rust_core': appInfo.rustCoreVersion,
        'database_schema': 'indexeddb-v2',
      },
      'currencies': MoneyFormatter.currencyMinorDigits,
      'preferences': AppSettings.fromStored(_store._settings).toJson(),
      'includes_goal_images': false,
      'goals': <Map<String, Object?>>[
        for (final g in _store._goals)
          <String, Object?>{
            ...WebLocalStore._goalToJson(g),
            'has_image': g.imagePath != null,
          },
      ],
      'transactions': _store._transactions
          .map(WebLocalStore._txToJson)
          .toList(),
      'savings_plans': _store._savingsPlans
          .map(
            (p) => WebLocalStore._planToJson(p.plan, p.baselineTransactionId),
          )
          .toList(),
      'future_me_letters': <Object?>[
        for (final entry in _store._letters.entries)
          <String, Object?>{
            'goal_id': entry.key,
            ...WebLocalStore._letterToJson(entry.value),
          },
      ],
    };
  }

  @override
  Future<ExportSummary> writeTo(String path, {bool overwrite = false}) async {
    final doc = await buildDocument();
    final json = '${const JsonEncoder.withIndent('  ').convert(doc)}\n';
    final name = path.trim().isEmpty ? suggestedFileName() : path.trim();
    _store._storage.downloadJson(name, json);
    return ExportSummary(
      path: name,
      goals: (doc['goals']! as List).length,
      transactions: (doc['transactions']! as List).length,
      plans: (doc['savings_plans']! as List).length,
    );
  }

  @override
  Future<ExportSummary?> exportToAndroidSaf({MethodChannel? channel}) async =>
      null;
}

class WebDownloadLocationPicker implements ExportLocationPicker {
  const WebDownloadLocationPicker();

  @override
  Future<String?> pickSavePath(String suggestedName) async => suggestedName;
}

class WebSavingsPlanRepository implements SavingsPlanRepository {
  WebSavingsPlanRepository(
    this._store, {
    this.engine = const WebSavingsPlannerEngine(),
  });

  final WebLocalStore _store;
  final WebSavingsPlannerEngine engine;

  @override
  Future<SavingsPlanContext> load(String goalId) async {
    final goal = _findGoal(goalId);
    final latest = _latestPlan(goalId);
    final latestTxId = _latestTransactionId(goalId);
    final events = latest == null || latest.plan.currency != goal.currency
        ? const <SavingsPlanLedgerEvent>[]
        : _loadLedgerEvents(goal, latest.baselineTransactionId);
    return SavingsPlanContext(
      goalId: goal.id,
      goalName: goal.name,
      targetMinor: goal.targetMinor,
      savedMinor: goal.savedMinor,
      currency: goal.currency,
      goalDeadline: goal.deadline,
      plan: latest?.plan,
      transactions: events,
      latestTransactionId: latestTxId,
    );
  }

  @override
  Future<List<SavedSavingsPlan>> history(String goalId) async {
    final items =
        _store._savingsPlans
            .where((p) => p.plan.goalId == goalId)
            .map((p) => p.plan)
            .toList()
          ..sort((a, b) => b.revision.compareTo(a.revision));
    return List<SavedSavingsPlan>.unmodifiable(items);
  }

  @override
  Future<SavedSavingsPlan> save({
    required SavingsPlanContext expected,
    required DateTime now,
    required DateTime startDate,
    required DateTime deadline,
    required PlannerFrequencyDto frequency,
    required int originalRegularMinor,
    required bool updateGoalDeadline,
  }) async {
    final goal = _findGoal(expected.goalId);
    final currentPlan = _latestPlan(goal.id);
    final latestTxId = _latestTransactionId(goal.id);
    if (goal.targetMinor != expected.targetMinor ||
        goal.savedMinor != expected.savedMinor ||
        goal.currency != expected.currency ||
        goal.deadline != expected.goalDeadline ||
        currentPlan?.plan.id != expected.plan?.id ||
        latestTxId != expected.latestTransactionId) {
      throw const SavingsPlanConflictException();
    }

    final baselineDate = SavingsGoal.normalizeDateOnly(now);
    final normalizedStart = SavingsGoal.normalizeDateOnly(startDate);
    final normalizedDeadline = SavingsGoal.normalizeDateOnly(deadline);
    final recommendation = engine.calculatePlan(
      PlannerInputDto(
        targetMinor: toPlatformInt64(goal.targetMinor),
        savedMinor: toPlatformInt64(goal.savedMinor),
        currency: goal.currency,
        today: plannerDateCode(baselineDate),
        startDate: plannerDateCode(normalizedStart),
        deadline: plannerDateCode(normalizedDeadline),
        frequency: frequency,
      ),
    );
    if (!recommendation.isFeasible ||
        recommendation.regularMinor.toInt() != originalRegularMinor) {
      throw const SavingsPlanConflictException();
    }

    final followsGoalDeadline =
        updateGoalDeadline || goal.deadline == normalizedDeadline;
    final saved = SavedSavingsPlan(
      id: SavingsGoal.generateId(),
      goalId: goal.id,
      revision: (currentPlan?.plan.revision ?? 0) + 1,
      createdAt: now.toUtc(),
      baselineDate: baselineDate,
      baselineTargetMinor: goal.targetMinor,
      baselineSavedMinor: goal.savedMinor,
      currency: goal.currency,
      startDate: normalizedStart,
      deadline: normalizedDeadline,
      frequency: frequency,
      originalRegularMinor: recommendation.regularMinor.toInt(),
      followsGoalDeadline: followsGoalDeadline,
    );

    return _store._runAtomic(() {
      if (updateGoalDeadline && goal.deadline != normalizedDeadline) {
        final idx = _store._goals.indexWhere((g) => g.id == goal.id);
        if (idx != -1) {
          _store._goals[idx] = _store._goals[idx].copyWith(
            deadline: normalizedDeadline,
            updatedAt: now.toUtc(),
          );
        }
      }
      _store._savingsPlans.add(
        _StoredSavingsPlan(plan: saved, baselineTransactionId: latestTxId),
      );
      return saved;
    });
  }

  SavingsGoal _findGoal(String goalId) {
    for (final g in _store._goals) {
      if (g.id == goalId) return _store._hydrateLetterMeta(g);
    }
    throw const SavingsPlanGoalNotFoundException();
  }

  _StoredSavingsPlan? _latestPlan(String goalId) {
    _StoredSavingsPlan? latest;
    for (final item in _store._savingsPlans) {
      if (item.plan.goalId == goalId &&
          (latest == null || item.plan.revision > latest.plan.revision)) {
        latest = item;
      }
    }
    return latest;
  }

  String? _latestTransactionId(String goalId) {
    for (var i = _store._transactions.length - 1; i >= 0; i--) {
      if (_store._transactions[i].goalId == goalId) {
        return _store._transactions[i].id;
      }
    }
    return null;
  }

  List<SavingsPlanLedgerEvent> _loadLedgerEvents(
    SavingsGoal goal,
    String? baselineTransactionId,
  ) {
    var afterBaseline = baselineTransactionId == null;
    final events = <SavingsPlanLedgerEvent>[];
    for (final tx in _store._transactions) {
      if (tx.goalId != goal.id) continue;
      if (!afterBaseline) {
        if (tx.id == baselineTransactionId) {
          afterBaseline = true;
        }
        continue;
      }
      events.add(
        SavingsPlanLedgerEvent(
          createdAt: tx.createdAt,
          deltaMinor: tx.kind == TransactionKindDto.deposit
              ? tx.amountMinor
              : -tx.amountMinor,
        ),
      );
    }
    return List<SavingsPlanLedgerEvent>.unmodifiable(events);
  }
}
