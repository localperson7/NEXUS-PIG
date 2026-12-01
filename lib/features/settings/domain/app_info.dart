import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// Version details read from real build metadata.
class AppInfo {
  const AppInfo({
    required this.version,
    required this.buildNumber,
    required this.rustCoreVersion,
  });

  /// `version` from the build's `version.json`, or null when unavailable.
  final String? version;
  final String? buildNumber;

  /// Version of the `nexus_pig_core` Rust crate, reported by the crate.
  final String rustCoreVersion;

  String get versionLabel {
    if (version == null) return 'неизвестна';
    return buildNumber == null || buildNumber!.isEmpty
        ? version!
        : '$version ($buildNumber)';
  }

  /// Reads `version.json`, which Flutter writes into `flutter_assets` at build
  /// time from `pubspec.yaml`.
  static Future<AppInfo> load({
    required String rustCoreVersion,
    AssetBundle? bundle,
  }) async {
    Map<String, Object?>? metadata;
    try {
      final text = await (bundle ?? rootBundle).loadString('version.json');
      metadata = jsonDecode(text) as Map<String, Object?>;
    } catch (_) {
      metadata = _readBesideExecutable();
    }
    return AppInfo(
      version: metadata?['version'] as String?,
      buildNumber: metadata?['build_number'] as String?,
      rustCoreVersion: rustCoreVersion,
    );
  }

  static Map<String, Object?>? _readBesideExecutable() {
    try {
      if (!(Platform.isLinux || Platform.isWindows)) return null;
      final file = File(
        p.join(
          p.dirname(Platform.resolvedExecutable),
          'data',
          'flutter_assets',
          'version.json',
        ),
      );
      if (!file.existsSync()) return null;
      return jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    } catch (_) {
      return null;
    }
  }
}
