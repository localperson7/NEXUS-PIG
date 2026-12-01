import 'dart:convert';

import 'package:flutter/services.dart';

import 'app_info_web.dart' if (dart.library.io) 'app_info_io.dart';

bool get isAndroidOsHost => isAndroidHost;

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

  /// Version of the `nexus_pig_core` Rust crate (or web BigInt engine).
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
      metadata = readExecutableVersionMetadata();
    }
    return AppInfo(
      version: metadata?['version'] as String?,
      buildNumber: metadata?['build_number'] as String?,
      rustCoreVersion: rustCoreVersion,
    );
  }
}
