import 'package:flutter/widgets.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  runApp(const NexusPigApp());
}
