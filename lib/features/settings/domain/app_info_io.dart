import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

bool get isAndroidHost => Platform.isAndroid;

Map<String, Object?>? readExecutableVersionMetadata() {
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
