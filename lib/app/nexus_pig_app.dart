import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_theme.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/home/presentation/home_screen.dart';

/// Root Flutter application widget for NEXUS PIG.
class NexusPigApp extends StatelessWidget {
  const NexusPigApp({super.key, SavingsCalculationEngine? engine})
    : _engine = engine ?? const RustSavingsEngine();

  final SavingsCalculationEngine _engine;

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: NexusColors.navSurface,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: MaterialApp(
        title: 'NEXUS PIG',
        debugShowCheckedModeBanner: false,
        theme: NexusTheme.dark,
        home: HomeScreen(engine: _engine),
      ),
    );
  }
}
