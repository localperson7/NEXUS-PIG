import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64, PlatformInt64Util;

/// Converts a Dart [int] into `flutter_rust_bridge`'s [PlatformInt64]
/// (`int` on native VM, `BigInt` on Web).
PlatformInt64 toPlatformInt64(int value) => PlatformInt64Util.from(value);
