import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/settings/data/sqlite_settings_repository.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/features/settings/domain/app_settings.dart';
import 'package:path/path.dart' as p;

/// The chosen file already exists and the user has not agreed to replace it.
class ExportTargetExistsException implements Exception {
  const ExportTargetExistsException(this.path);
  final String path;
}

/// Writing the export failed. Stored records are never affected.
class ExportWriteException implements Exception {
  const ExportWriteException(this.message);
  final String message;
}

/// Counts of what one export contained.
class ExportSummary {
  const ExportSummary({
    required this.path,
    required this.goals,
    required this.transactions,
    required this.plans,
  });

  final String path;
  final int goals;
  final int transactions;
  final int plans;
}

/// Asks the user where to save a file. Null means the user cancelled.
abstract class ExportLocationPicker {
  Future<String?> pickSavePath(String suggestedName);
}

/// System save dialog from `package:file_selector`.
class FileSelectorExportLocationPicker implements ExportLocationPicker {
  const FileSelectorExportLocationPicker();

  static bool get isSupported =>
      Platform.isLinux || Platform.isMacOS || Platform.isWindows;

  static bool get isPlatformSupported => isSupported || Platform.isAndroid;

  @override
  Future<String?> pickSavePath(String suggestedName) async {
    final location = await getSaveLocation(
      suggestedName: suggestedName,
      confirmButtonText: 'Сохранить',
      acceptedTypeGroups: const <XTypeGroup>[
        XTypeGroup(
          label: 'JSON',
          extensions: <String>['json'],
          mimeTypes: <String>['application/json'],
        ),
      ],
    );
    return location?.path;
  }
}

/// Builds a read-only JSON export of goals, the ledger and planner revisions.
///
/// Format `nexus-pig-export`, schema version 2, documented in
/// `docs/EXPORT_FORMAT.md`. Financial integers are decimal strings to preserve
/// the signed 64-bit SQLite values in every JSON reader.
class DataExportService {
  DataExportService(
    this._database, {
    required this.appInfo,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const String format = 'nexus-pig-export';
  static const int schemaVersion = 2;

  final GoalsDatabase _database;
  final AppInfo appInfo;
  final DateTime Function() _clock;

  static const Map<String, int> _minorDigits = <String, int>{
    'UZS': 0,
    'USD': 2,
    'EUR': 2,
  };

  String suggestedFileName() {
    final now = _clock();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'nexus-pig-export-${now.year}-${two(now.month)}-${two(now.day)}.json';
  }

  /// Reads one consistent snapshot of the records.
  Future<Map<String, Object?>> buildDocument() async {
    return _database.rawDatabase.transaction((txn) async {
      final goals = await txn.query(
        GoalsDatabase.goalsTable,
        orderBy: 'created_at_ms ASC, id ASC',
      );
      final transactions = await txn.query(
        GoalsDatabase.transactionsTable,
        orderBy: 'created_at_ms ASC, rowid ASC',
      );
      final plans = await txn.query(
        GoalsDatabase.savingsPlansTable,
        orderBy: 'goal_id ASC, revision ASC',
      );
      final letters = await txn.query(
        GoalsDatabase.futureMeTable,
        orderBy: 'created_at_ms ASC, goal_id ASC',
      );
      final settings = await txn.query(
        GoalsDatabase.appSettingsTable,
        columns: const ['key', 'value'],
      );
      return <String, Object?>{
        'format': format,
        'schema_version': schemaVersion,
        'exported_at': _iso(_clock().millisecondsSinceEpoch),
        'app': <String, Object?>{
          'name': 'NEXUS PIG',
          'version': appInfo.versionLabel,
          'rust_core': appInfo.rustCoreVersion,
          'database_schema': GoalsDatabase.schemaVersion,
        },
        'currencies': _minorDigits,
        'preferences': AppSettings.fromStored(
          SqliteSettingsRepository.decodeRows(settings),
        ).toJson(),
        'includes_goal_images': false,
        'goals': goals.map(_goal).toList(),
        'transactions': transactions.map(_transaction).toList(),
        'savings_plans': plans.map(_plan).toList(),
        'future_me_letters': letters.map(_letter).toList(),
      };
    }, exclusive: false);
  }

  static const String androidExportChannelName = 'com.nexuspig.nexus_pig/export';
  static const MethodChannel _defaultAndroidChannel = MethodChannel(
    androidExportChannelName,
  );

  /// Exports a consistent JSON snapshot on Android via the Storage Access
  /// Framework (`ACTION_CREATE_DOCUMENT`), requiring no storage permissions.
  ///
  /// Returns `null` if the user cancels the system document picker.
  Future<ExportSummary?> exportToAndroidSaf({MethodChannel? channel}) async {
    final document = await buildDocument();
    final json = const JsonEncoder.withIndent('  ').convert(document);
    final effectiveChannel = channel ?? _defaultAndroidChannel;
    try {
      final savedName = await effectiveChannel.invokeMethod<String?>(
        'saveJsonDocument',
        <String, Object?>{
          'suggestedName': suggestedFileName(),
          'jsonContent': '$json\n',
        },
      );
      if (savedName == null || savedName.trim().isEmpty) {
        return null;
      }
      return ExportSummary(
        path: savedName.trim(),
        goals: (document['goals']! as List).length,
        transactions: (document['transactions']! as List).length,
        plans: (document['savings_plans']! as List).length,
      );
    } on PlatformException catch (error) {
      throw ExportWriteException(
        error.message ?? 'Не удалось сохранить файл экспорта.',
      );
    } on MissingPluginException {
      throw UnimplementedError('Android export channel is unavailable.');
    }
  }

  /// Publishes a complete export in the chosen directory. On Linux the
  /// no-overwrite path uses an atomic hard link, and the file is private.
  Future<ExportSummary> writeTo(String path, {bool overwrite = false}) async {
    final target = File(p.absolute(path));
    Directory? staging;
    try {
      final targetType = await FileSystemEntity.type(
        target.path,
        followLinks: false,
      );
      if (await _isDatabaseFile(target, targetType)) {
        throw const ExportWriteException(
          'Выберите файл вне базы данных приложения',
        );
      }
      if (targetType == FileSystemEntityType.file && !overwrite) {
        throw ExportTargetExistsException(target.path);
      }
      if (targetType != FileSystemEntityType.notFound &&
          targetType != FileSystemEntityType.file) {
        throw const ExportWriteException('Выберите обычный файл');
      }

      final document = await buildDocument();
      final json = const JsonEncoder.withIndent('  ').convert(document);
      staging = await target.parent.createTemp('.nexus-pig-export-');
      final temp = File(p.join(staging.path, 'export.json'));
      await temp.writeAsString('$json\n', flush: true);

      if (Platform.isLinux) {
        final result = await Process.run('chmod', ['600', '--', temp.path]);
        if (result.exitCode != 0) {
          throw const ExportWriteException(
            'Не удалось ограничить доступ к файлу',
          );
        }
      }
      await _publish(temp, target, overwrite: overwrite);

      return ExportSummary(
        path: target.path,
        goals: (document['goals']! as List).length,
        transactions: (document['transactions']! as List).length,
        plans: (document['savings_plans']! as List).length,
      );
    } on FileSystemException catch (error) {
      throw ExportWriteException(error.osError?.message ?? error.message);
    } on ProcessException catch (error) {
      throw ExportWriteException(error.message);
    } finally {
      if (staging != null) {
        try {
          await staging.delete(recursive: true);
        } on FileSystemException {
          // Retain the original outcome. The staging directory is private.
        }
      }
    }
  }

  Future<bool> _isDatabaseFile(
    File target,
    FileSystemEntityType targetType,
  ) async {
    if (_database.path == ':memory:') return false;
    final databasePath = p.normalize(p.absolute(_database.path));
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      final protectedPath = '$databasePath$suffix';
      if (p.normalize(target.path) == protectedPath) return true;
      if (targetType == FileSystemEntityType.file &&
          await File(protectedPath).exists() &&
          await FileSystemEntity.identical(target.path, protectedPath)) {
        return true;
      }
    }
    return false;
  }

  static Future<void> _publish(
    File temp,
    File target, {
    required bool overwrite,
  }) async {
    if (overwrite) {
      await temp.rename(target.path);
      return;
    }

    if (Platform.isLinux) {
      final result = await Process.run('ln', [
        '-T',
        '--',
        temp.path,
        target.path,
      ]);
      if (result.exitCode == 0) return;
      if (await FileSystemEntity.type(target.path, followLinks: false) ==
          FileSystemEntityType.file) {
        throw ExportTargetExistsException(target.path);
      }
    }

    // Reserve the name exclusively on other platforms and filesystems
    // that do not support hard links.
    try {
      await target.create(exclusive: true);
    } on PathExistsException {
      throw ExportTargetExistsException(target.path);
    }
    try {
      await temp.rename(target.path);
    } on FileSystemException {
      try {
        await target.delete();
      } on FileSystemException {
        // Report the rename failure.
      }
      rethrow;
    }
  }

  static Map<String, Object?> _goal(Map<String, Object?> row) {
    final currency = row['currency'] as String;
    return <String, Object?>{
      'id': row['id'],
      'name': row['name'],
      'currency': currency,
      'target_minor': row['target_minor'].toString(),
      'target': _decimal(row['target_minor'] as int, currency),
      'saved_minor': row['saved_minor'].toString(),
      'saved': _decimal(row['saved_minor'] as int, currency),
      'deadline': row['deadline_iso'],
      'is_featured': row['is_featured'] == 1,
      'has_image': row['image_ref'] != null,
      'created_at': _iso(row['created_at_ms'] as int),
      'updated_at': _iso(row['updated_at_ms'] as int),
    };
  }

  static Map<String, Object?> _transaction(Map<String, Object?> row) {
    final currency = row['currency'] as String;
    final originalCurrency = row['original_currency'] as String?;
    final originalMinor = row['original_amount_minor'] as int?;
    final effectiveMs = row['rate_effective_at_ms'] as int?;
    final retrievedMs = row['rate_retrieved_at_ms'] as int?;
    return <String, Object?>{
      'id': row['id'],
      'goal_id': row['goal_id'],
      'kind': row['kind'],
      'amount_minor': row['amount_minor'].toString(),
      'amount': _decimal(row['amount_minor'] as int, currency),
      'currency': currency,
      'note': row['note'],
      'created_at': _iso(row['created_at_ms'] as int),
      'reverses_transaction_id': row['reversed_transaction_id'],
      'idempotency_key': row['idempotency_key'],
      'original': originalCurrency == null || originalMinor == null
          ? null
          : <String, Object?>{
              'amount_minor': originalMinor.toString(),
              'amount': _decimal(originalMinor, originalCurrency),
              'currency': originalCurrency,
            },
      'rate': row['rate_numerator'] == null
          ? null
          : <String, Object?>{
              'numerator': row['rate_numerator'].toString(),
              'denominator': row['rate_denominator'].toString(),
              'display': row['rate_display'],
              'provider': row['rate_provider'],
              'effective_at': effectiveMs == null ? null : _iso(effectiveMs),
              'retrieved_at': retrievedMs == null ? null : _iso(retrievedMs),
            },
    };
  }

  static Map<String, Object?> _letter(Map<String, Object?> row) => {
    'goal_id': row['goal_id'],
    'body': row['body'],
    'created_at': _iso(row['created_at_ms'] as int),
    'updated_at': _iso(row['updated_at_ms'] as int),
    'revealed_at': row['revealed_at_ms'] == null
        ? null
        : _iso(row['revealed_at_ms'] as int),
  };

  static Map<String, Object?> _plan(Map<String, Object?> row) {
    final currency = row['currency'] as String;
    return <String, Object?>{
      'id': row['id'],
      'goal_id': row['goal_id'],
      'revision': row['revision'],
      'created_at': _iso(row['created_at_ms'] as int),
      'baseline_date': row['baseline_date_iso'],
      'baseline_target_minor': row['baseline_target_minor'].toString(),
      'baseline_saved_minor': row['baseline_saved_minor'].toString(),
      'currency': currency,
      'start_date': row['start_date_iso'],
      'deadline': row['deadline_iso'],
      'frequency': row['frequency'],
      'schedule_version': row['schedule_version'],
      'original_regular_minor': row['original_regular_minor'].toString(),
      'original_regular': _decimal(
        row['original_regular_minor'] as int,
        currency,
      ),
      'follows_goal_deadline': row['follows_goal_deadline'] == 1,
      'baseline_transaction_id': row['baseline_transaction_id'],
    };
  }

  static String _iso(int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();

  /// Exact decimal text from integer minor units, without floating point.
  static String _decimal(int minor, String currency) {
    final digits = _minorDigits[currency] ?? 0;
    final negative = minor < 0;
    final abs = minor.abs().toString();
    if (digits == 0) return '${negative ? '-' : ''}$abs';
    final padded = abs.padLeft(digits + 1, '0');
    final whole = padded.substring(0, padded.length - digits);
    final fraction = padded.substring(padded.length - digits);
    return '${negative ? '-' : ''}$whole.$fraction';
  }
}
