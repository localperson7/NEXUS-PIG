import 'app/bootstrap_native.dart'
    if (dart.library.js_interop) 'app/bootstrap_web.dart';

Future<void> main() => bootstrapApp();
