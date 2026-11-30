import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';

String _resolveRustLibraryPath() {
  final fileName = Platform.isLinux
      ? 'libnexus_pig_core.so'
      : Platform.isMacOS
      ? 'libnexus_pig_core.dylib'
      : 'nexus_pig_core.dll';

  final candidates = <String>[
    '${Directory.current.path}/rust/target/debug/$fileName',
    '${Directory.current.path}/../rust/target/debug/$fileName',
  ];

  for (final candidate in candidates) {
    if (File(candidate).existsSync()) {
      return candidate;
    }
  }

  throw StateError(
    'Could not find compiled Rust shared library ($fileName). '
    'Run `cargo build` inside `rust/` first. Checked: $candidates',
  );
}

void main() {
  setUpAll(() async {
    final libPath = _resolveRustLibraryPath();
    await RustLib.init(externalLibrary: ExternalLibrary.open(libPath));
  });

  group('Real Dart -> Rust FFI execution', () {
    test('engineVersion() returns crate semantic version', () {
      expect(engineVersion(), '0.1.0');
    });

    test(
      'demoFeaturedGoalProgress() returns exact Pixel 11 Pro UZS metrics',
      () {
        final dto = demoFeaturedGoalProgress();

        expect(dto.currency, CurrencyDto.uzs);
        expect(dto.savedMinor, 4250000);
        expect(dto.targetMinor, 17000000);
        expect(dto.remainingMinor, 12750000);
        expect(dto.overfundedMinor, 0);
        expect(dto.rawProgressBps, BigInt.from(2500));
        expect(dto.clampedProgressBps, 2500);
        expect(dto.isCompleted, isFalse);
        expect(dto.isOverfunded, isFalse);
      },
    );

    test('computeGoalProgress() handles zero, partial, 100%, overfunded', () {
      final zero = computeGoalProgress(
        savedMinor: 0,
        targetMinor: 1000000,
        currency: CurrencyDto.uzs,
      );
      expect(zero.remainingMinor, 1000000);
      expect(zero.overfundedMinor, 0);
      expect(zero.rawProgressBps, BigInt.zero);
      expect(zero.clampedProgressBps, 0);
      expect(zero.isCompleted, isFalse);
      expect(zero.isOverfunded, isFalse);

      final partial = computeGoalProgress(
        savedMinor: 333333,
        targetMinor: 1000000,
        currency: CurrencyDto.usd,
      );
      expect(partial.currency, CurrencyDto.usd);
      expect(partial.remainingMinor, 666667);
      expect(partial.overfundedMinor, 0);
      expect(partial.rawProgressBps, BigInt.from(3333));
      expect(partial.clampedProgressBps, 3333);
      expect(partial.isCompleted, isFalse);
      expect(partial.isOverfunded, isFalse);

      final exact = computeGoalProgress(
        savedMinor: 500000,
        targetMinor: 500000,
        currency: CurrencyDto.eur,
      );
      expect(exact.currency, CurrencyDto.eur);
      expect(exact.remainingMinor, 0);
      expect(exact.overfundedMinor, 0);
      expect(exact.rawProgressBps, BigInt.from(10000));
      expect(exact.clampedProgressBps, 10000);
      expect(exact.isCompleted, isTrue);
      expect(exact.isOverfunded, isFalse);

      final overfunded = computeGoalProgress(
        savedMinor: 750000,
        targetMinor: 500000,
        currency: CurrencyDto.eur,
      );
      expect(overfunded.remainingMinor, 0);
      expect(overfunded.overfundedMinor, 250000);
      expect(overfunded.rawProgressBps, BigInt.from(15000));
      expect(overfunded.clampedProgressBps, 10000);
      expect(overfunded.isCompleted, isTrue);
      expect(overfunded.isOverfunded, isTrue);
    });

    test('computeGoalProgress() rejects negative and zero targets', () {
      expect(
        () => computeGoalProgress(
          savedMinor: -1,
          targetMinor: 1000,
          currency: CurrencyDto.uzs,
        ),
        throwsA(anything),
      );
      expect(
        () => computeGoalProgress(
          savedMinor: 0,
          targetMinor: 0,
          currency: CurrencyDto.usd,
        ),
        throwsA(anything),
      );
      expect(
        () => computeGoalProgress(
          savedMinor: 100,
          targetMinor: -500,
          currency: CurrencyDto.eur,
        ),
        throwsA(anything),
      );
    });

    test('computePortfolioSummary() aggregates multiple goals accurately', () {
      final summary = computePortfolioSummary(
        goals: const <GoalInputDto>[
          GoalInputDto(
            targetMinor: 100000,
            savedMinor: 25000,
            currency: CurrencyDto.usd,
          ),
          GoalInputDto(
            targetMinor: 100000,
            savedMinor: 100000,
            currency: CurrencyDto.usd,
          ),
          GoalInputDto(
            targetMinor: 200000,
            savedMinor: 250000,
            currency: CurrencyDto.usd,
          ),
        ],
        currency: CurrencyDto.usd,
      );

      expect(summary.currency, CurrencyDto.usd);
      expect(summary.goalCount, 3);
      expect(summary.totalSavedMinor, 375000);
      expect(summary.totalTargetMinor, 400000);
      expect(summary.totalRemainingMinor, 75000);
      expect(summary.totalOverfundedMinor, 50000);
      expect(summary.rawProgressBps, BigInt.from(9375));
      expect(summary.clampedProgressBps, 9375);

      expect(
        () => computePortfolioSummary(
          goals: const <GoalInputDto>[],
          currency: CurrencyDto.usd,
        ),
        throwsA(anything),
      );

      expect(
        () => computePortfolioSummary(
          goals: const <GoalInputDto>[
            GoalInputDto(
              targetMinor: 100000,
              savedMinor: 50000,
              currency: CurrencyDto.eur,
            ),
          ],
          currency: CurrencyDto.usd,
        ),
        throwsA(anything),
      );
    });
  });

  group('Full NexusPigApp powered by real RustSavingsEngine', () {
    testWidgets(
      'renders Home screen with live Rust FFI calculations and opens bottom sheet',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          const NexusPigApp(engine: RustSavingsEngine()),
        );
        await tester.pumpAndSettle();

        // Starts in honest Empty State when no real goals are stored.
        expect(find.text('NEXUS PIG'), findsOneWidget);
        expect(find.text('Save smarter. Dream bigger.'), findsOneWidget);
        expect(find.text('Создайте первую цель'), findsOneWidget);

        // Activate isolated Demo Preview backed by live Rust demo API.
        await tester.ensureVisible(find.text('Посмотреть демо-пример'));
        await tester.tap(find.text('Посмотреть демо-пример'));
        await tester.pumpAndSettle();

        expect(find.text('Google Pixel 11 Pro'), findsOneWidget);
        expect(find.text('4 250 000'), findsOneWidget);
        expect(find.text('UZS'), findsOneWidget);
        expect(find.text('Цель 17 000 000 UZS'), findsOneWidget);
        expect(find.text('12 750 000 UZS'), findsOneWidget);
        expect(find.text('1 активная цель · из 17 000 000 UZS'), findsOneWidget);
        expect(find.text('25%'), findsNWidgets(2));
        expect(find.text('1 цель · Демо'), findsOneWidget);
        expect(find.text('Rust core v0.1.0'), findsOneWidget);

        await tester.ensureVisible(find.text('Добавить деньги'));
        await tester.tap(find.text('Добавить деньги'));
        await tester.pumpAndSettle();

        expect(
          find.text('Пополнение доступно для ваших целей'),
          findsOneWidget,
        );
        await tester.tap(find.text('Понятно'));
        await tester.pumpAndSettle();

        expect(
          find.text('Пополнение доступно для ваших целей'),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
