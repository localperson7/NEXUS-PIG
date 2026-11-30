import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';

const String _stage = String.fromEnvironment(
  'SCREENSHOT_STAGE',
  defaultValue: 'iter_a',
);

Future<void> _loadFonts() async {
  Future<void> loadFamily(String family, List<String> paths) async {
    final loader = FontLoader(family);
    for (final path in paths) {
      final file = File(path);
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
      }
    }
    await loader.load();
  }

  await loadFamily('NotoSans', <String>[
    'assets/fonts/NotoSans-Regular.ttf',
    'assets/fonts/NotoSans-Medium.ttf',
    'assets/fonts/NotoSans-Bold.ttf',
  ]);
  await loadFamily('JetBrainsMono', <String>[
    'assets/fonts/JetBrainsMono-Regular.ttf',
    'assets/fonts/JetBrainsMono-Medium.ttf',
    'assets/fonts/JetBrainsMono-SemiBold.ttf',
  ]);

  final home = Platform.environment['HOME'];
  if (home != null) {
    final materialIconsPath =
        '$home/.local/share/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
    if (await File(materialIconsPath).exists()) {
      await loadFamily('MaterialIcons', <String>[materialIconsPath]);
    }
  }
}

void main() {
  setUpAll(() async {
    final libPath = File('rust/target/debug/libnexus_pig_core.so').absolute.path;
    await RustLib.init(externalLibrary: ExternalLibrary.open(libPath));
    await _loadFonts();
    await Directory('docs/screenshots/$_stage').create(recursive: true);
  });

  final viewports = <(String, Size)>[
    ('360x800', const Size(360, 800)),
    ('390x844', const Size(390, 844)),
    ('430x932', const Size(430, 932)),
  ];

  for (final (label, size) in viewports) {
    testWidgets('capture mobile screenshot $label', (tester) async {
      const dpr = 2.0;
      tester.view.devicePixelRatio = dpr;
      tester.view.physicalSize = Size(size.width * dpr, size.height * dpr);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const NexusPigApp(engine: RustSavingsEngine()),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 1200));

      await expectLater(
        find.byType(NexusPigApp),
        matchesGoldenFile('../docs/screenshots/$_stage/home_$label.png'),
      );
    });
  }
}
