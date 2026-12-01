import 'package:flutter/services.dart';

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

/// Platform-neutral contract for exporting local financial records as JSON.
abstract class DataExportPort {
  String suggestedFileName();

  Future<Map<String, Object?>> buildDocument();

  Future<ExportSummary> writeTo(String path, {bool overwrite = false});

  Future<ExportSummary?> exportToAndroidSaf({MethodChannel? channel});
}
