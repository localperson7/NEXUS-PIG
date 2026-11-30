import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/home/presentation/widgets/bottom_nav_bar.dart';
import 'package:nexus_pig/features/home/presentation/widgets/featured_goal_card.dart';
import 'package:nexus_pig/features/home/presentation/widgets/home_header.dart';
import 'package:nexus_pig/features/home/presentation/widgets/nexus_pig_logo.dart';
import 'package:nexus_pig/features/home/presentation/widgets/piggy_bank_visualizer.dart';
import 'package:nexus_pig/features/home/presentation/widgets/pixel_product_artwork.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

class _FakeSavingsEngine implements SavingsCalculationEngine {
  const _FakeSavingsEngine();

  @override
  GoalProgressDto demoFeaturedGoalProgress() {
    return computeGoalProgress(
      savedMinor: 4250000,
      targetMinor: 17000000,
      currency: CurrencyDto.uzs,
    );
  }

  @override
  GoalProgressDto computeGoalProgress({
    required int savedMinor,
    required int targetMinor,
    required CurrencyDto currency,
  }) {
    final remaining = targetMinor > savedMinor ? targetMinor - savedMinor : 0;
    final overfunded = savedMinor > targetMinor ? savedMinor - targetMinor : 0;
    final rawBps = targetMinor > 0 ? (savedMinor * 10000) ~/ targetMinor : 0;
    final clampedBps = rawBps.clamp(0, 10000);
    return GoalProgressDto(
      currency: currency,
      targetMinor: targetMinor,
      savedMinor: savedMinor,
      remainingMinor: remaining,
      overfundedMinor: overfunded,
      rawProgressBps: BigInt.from(rawBps),
      clampedProgressBps: clampedBps,
      isCompleted: savedMinor >= targetMinor,
      isOverfunded: savedMinor > targetMinor,
    );
  }

  @override
  PortfolioSummaryDto computePortfolioSummary({
    required List<GoalInputDto> goals,
    required CurrencyDto currency,
  }) {
    var totalSaved = 0;
    var totalTarget = 0;
    var totalRemaining = 0;
    var totalOverfunded = 0;
    for (final goal in goals) {
      totalSaved += goal.savedMinor;
      totalTarget += goal.targetMinor;
      if (goal.targetMinor > goal.savedMinor) {
        totalRemaining += goal.targetMinor - goal.savedMinor;
      } else {
        totalOverfunded += goal.savedMinor - goal.targetMinor;
      }
    }
    final rawBps = totalTarget > 0 ? (totalSaved * 10000) ~/ totalTarget : 0;
    final clampedBps = rawBps.clamp(0, 10000);
    return PortfolioSummaryDto(
      currency: currency,
      goalCount: goals.length,
      totalSavedMinor: totalSaved,
      totalTargetMinor: totalTarget,
      totalRemainingMinor: totalRemaining,
      totalOverfundedMinor: totalOverfunded,
      clampedProgressBps: clampedBps,
      rawProgressBps: BigInt.from(rawBps),
    );
  }

  @override
  String engineVersion() => '0.1.0';
}

Future<void> _configureViewport(
  WidgetTester tester,
  Size size,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  const fakeEngine = _FakeSavingsEngine();

  group('HomeScreen core rendering & values', () {
    testWidgets(
      'renders brand header, demo labels, featured goal, and consistent computed values',
      (WidgetTester tester) async {
        await _configureViewport(tester, const Size(390, 844));
        await tester.pumpWidget(const NexusPigApp(engine: fakeEngine));
        await tester.pumpAndSettle();

        expect(find.byType(NexusPigLogo), findsOneWidget);
        expect(find.byType(HomeHeader), findsOneWidget);
        expect(find.byType(FeaturedGoalCard), findsOneWidget);
        expect(find.byType(PixelProductArtwork), findsOneWidget);
        expect(find.byType(PiggyBankVisualizer), findsOneWidget);
        expect(find.byType(NexusBottomNavBar), findsOneWidget);

        expect(find.text('NEXUS PIG'), findsOneWidget);
        expect(find.text('Save smarter. Dream bigger.'), findsOneWidget);
        expect(find.text('Всего накоплено'), findsOneWidget);
        expect(find.text('Демо · UZS'), findsOneWidget);
        expect(find.text('Активная цель'), findsOneWidget);
        expect(find.text('1 цель · Демо'), findsOneWidget);
        expect(find.text('Google Pixel 11 Pro'), findsOneWidget);
        expect(find.text('Rust core v0.1.0'), findsOneWidget);

        expect(find.text('4 250 000'), findsOneWidget);
        expect(find.text('UZS'), findsOneWidget);
        expect(find.text('Цель 17 000 000 UZS'), findsOneWidget);
        expect(find.text('12 750 000 UZS'), findsOneWidget);
        expect(find.text('1 активная цель · из 17 000 000 UZS'), findsOneWidget);
        expect(find.text('25%'), findsNWidgets(2));
        expect(
          find.text(
            'Локальный виртуальный трекер · Данные хранятся только на устройстве',
          ),
          findsOneWidget,
        );
        expect(find.text('Добавить деньги'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('HomeScreen interactions', () {
    testWidgets(
      'Добавить деньги opens honest Stage 03 bottom sheet and Понятно closes it',
      (WidgetTester tester) async {
        await _configureViewport(tester, const Size(390, 844));
        await tester.pumpWidget(const NexusPigApp(engine: fakeEngine));
        await tester.pumpAndSettle();

        final addButton = find.text('Добавить деньги');
        await tester.ensureVisible(addButton);
        await tester.tap(addButton);
        await tester.pumpAndSettle();

        expect(find.text('Этап 03 · Скоро'), findsOneWidget);
        expect(find.text('Добавление пополнений'), findsOneWidget);
        expect(find.text('Понятно'), findsOneWidget);

        await tester.tap(find.text('Понятно'));
        await tester.pumpAndSettle();

        expect(find.text('Добавление пополнений'), findsNothing);
        expect(find.text('NEXUS PIG'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'disabled future nav tabs and unavailable Settings button stay on Home and show honest feedback',
      (WidgetTester tester) async {
        await _configureViewport(tester, const Size(390, 844));
        await tester.pumpWidget(const NexusPigApp(engine: fakeEngine));
        await tester.pumpAndSettle();

        final navBar = find.byType(NexusBottomNavBar);

        await tester.tap(
          find.descendant(of: navBar, matching: find.text('Цели')),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Раздел «Цели» запланирован на Этап 02.'),
          findsOneWidget,
        );
        expect(find.text('Google Pixel 11 Pro'), findsOneWidget);

        await tester.tap(
          find.descendant(of: navBar, matching: find.text('История')),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Раздел «История» запланирован на Этап 04.'),
          findsOneWidget,
        );
        expect(find.text('Google Pixel 11 Pro'), findsOneWidget);

        await tester.tap(
          find.descendant(of: navBar, matching: find.text('Настройки')),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Раздел «Настройки» запланирован на Этап 06.'),
          findsOneWidget,
        );
        expect(find.text('Google Pixel 11 Pro'), findsOneWidget);

        // Dismiss SnackBar before testing header Settings button.
        ScaffoldMessenger.of(
          tester.element(find.byType(HomeHeader)),
        ).hideCurrentSnackBar();
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.byType(HomeHeader),
            matching: find.byIcon(Icons.tune_rounded),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Раздел «Настройки» запланирован на Этап 06.'),
          findsOneWidget,
        );
        expect(find.text('Google Pixel 11 Pro'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Responsive viewports (zero overflow)', () {
    final viewports = <String, Size>{
      'compact phone 360x800': const Size(360, 800),
      'standard phone 390x844': const Size(390, 844),
      'large phone 430x932': const Size(430, 932),
      'tablet 800x1280': const Size(800, 1280),
    };

    for (final entry in viewports.entries) {
      testWidgets('renders cleanly without overflow on ${entry.key}', (
        WidgetTester tester,
      ) async {
        await _configureViewport(tester, entry.value);
        await tester.pumpWidget(const NexusPigApp(engine: fakeEngine));
        await tester.pumpAndSettle();

        expect(find.text('NEXUS PIG'), findsOneWidget);
        expect(find.text('Google Pixel 11 Pro'), findsOneWidget);
        expect(find.text('4 250 000'), findsOneWidget);
        expect(find.text('Добавить деньги'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(find.text('Добавить деньги'));
        await tester.tap(find.text('Добавить деньги'));
        await tester.pumpAndSettle();

        expect(find.text('Добавление пополнений'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Понятно'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('Accessibility: reduced motion & text scaling', () {
    testWidgets('respects reduced motion (disableAnimations: true)', (
      WidgetTester tester,
    ) async {
      await _configureViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(
            size: Size(390, 844),
            disableAnimations: true,
          ),
          child: NexusPigApp(engine: fakeEngine),
        ),
      );
      await tester.pump();

      // With reduced motion enabled, staggered entrance completes immediately.
      final opacities = tester.widgetList<Opacity>(find.byType(Opacity));
      expect(opacities, isNotEmpty);
      for (final opacity in opacities) {
        expect(opacity.opacity, 1.0);
      }

      expect(find.text('NEXUS PIG'), findsOneWidget);
      expect(find.text('Google Pixel 11 Pro'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('Добавить деньги'));
      await tester.tap(find.text('Добавить деньги'));
      await tester.pumpAndSettle();
      expect(find.text('Добавление пополнений'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'renders without overflow at TextScaler.linear(1.3) on compact 360x800',
      (WidgetTester tester) async {
        await _configureViewport(tester, const Size(360, 800));
        await tester.pumpWidget(
          const MediaQuery(
            data: MediaQueryData(
              size: Size(360, 800),
              textScaler: TextScaler.linear(1.3),
            ),
            child: NexusPigApp(engine: fakeEngine),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('NEXUS PIG'), findsOneWidget);
        expect(find.text('Google Pixel 11 Pro'), findsOneWidget);
        expect(find.text('4 250 000'), findsOneWidget);
        expect(find.text('Добавить деньги'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(find.text('Добавить деньги'));
        await tester.tap(find.text('Добавить деньги'));
        await tester.pumpAndSettle();

        expect(find.text('Добавление пополнений'), findsOneWidget);
        expect(find.text('Понятно'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
