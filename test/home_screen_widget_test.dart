import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_picker.dart';
import 'package:nexus_pig/features/goals/presentation/goal_studio_screen.dart';
import 'package:nexus_pig/features/goals/presentation/goals_screen.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/home/presentation/widgets/bottom_nav_bar.dart';
import 'package:nexus_pig/features/home/presentation/widgets/featured_goal_card.dart';
import 'package:nexus_pig/features/home/presentation/widgets/home_header.dart';
import 'package:nexus_pig/features/home/presentation/widgets/nexus_pig_logo.dart';
import 'package:nexus_pig/features/home/presentation/widgets/piggy_bank_visualizer.dart';
import 'package:nexus_pig/features/home/presentation/widgets/pixel_product_artwork.dart';
import 'package:nexus_pig/features/settings/presentation/settings_screen.dart';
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
  CurrencyMetadataDto currencyMetadata(CurrencyDto currency) {
    switch (currency) {
      case CurrencyDto.uzs:
        return const CurrencyMetadataDto(
          currency: CurrencyDto.uzs,
          code: 'UZS',
          symbol: "so'm",
          decimalPlaces: 0,
        );
      case CurrencyDto.usd:
        return const CurrencyMetadataDto(
          currency: CurrencyDto.usd,
          code: 'USD',
          symbol: r'$',
          decimalPlaces: 2,
        );
      case CurrencyDto.eur:
        return const CurrencyMetadataDto(
          currency: CurrencyDto.eur,
          code: 'EUR',
          symbol: '€',
          decimalPlaces: 2,
        );
      case CurrencyDto.rub:
      case CurrencyDto.byn:
        return CurrencyMetadataDto(currency: currency, code: currency.name.toUpperCase(), symbol: currency == CurrencyDto.rub ? '₽' : 'Br', decimalPlaces: 2);
    }
  }

  @override
  String validateGoalName(String rawName) {
    final trimmed = rawName.trim();
    if (trimmed.isEmpty) {
      throw const GoalValidationException('Введите название цели.');
    }
    return trimmed;
  }

  @override
  int parseTargetAmount(String rawInput, CurrencyDto currency) {
    final compact = rawInput.replaceAll(RegExp(r'\s+'), '');
    final parsed = int.tryParse(compact);
    if (parsed == null || parsed <= 0) {
      throw const GoalValidationException('Введите корректную целевую сумму.');
    }
    return currency == CurrencyDto.uzs ? parsed : parsed * 100;
  }

  @override
  NewGoalValidationDto validateAndPreviewNewGoal({
    required String rawName,
    required String rawTargetAmount,
    required CurrencyDto currency,
  }) {
    final normalizedName = validateGoalName(rawName);
    final targetMinor = parseTargetAmount(rawTargetAmount, currency);
    return NewGoalValidationDto(
      normalizedName: normalizedName,
      targetMinor: targetMinor,
      currency: currency,
      initialProgress: computeGoalProgress(
        savedMinor: 0,
        targetMinor: targetMinor,
        currency: currency,
      ),
    );
  }

  @override
  ValidatedTransactionDto validateTransaction({
    required String rawAmount,
    required TransactionKindDto kind,
    required CurrencyDto goalCurrency,
    required CurrencyDto requestedCurrency,
    required int currentSavedMinor,
    required int targetMinor,
    String? rawNote,
  }) {
    if (goalCurrency != requestedCurrency) {
      throw const GoalValidationException(
        'Операции в другой валюте появятся на Этапе 04',
      );
    }
    final amountMinor = parseTargetAmount(rawAmount, goalCurrency);
    final resultingSaved = kind == TransactionKindDto.deposit
        ? currentSavedMinor + amountMinor
        : currentSavedMinor - amountMinor;
    if (resultingSaved < 0) {
      throw const GoalValidationException('Нельзя забрать больше накопленного');
    }
    final normalizedNote = rawNote?.trim();
    return ValidatedTransactionDto(
      kind: kind,
      amountMinor: amountMinor,
      currency: goalCurrency,
      normalizedNote: (normalizedNote == null || normalizedNote.isEmpty)
          ? null
          : normalizedNote,
      resultingSavedMinor: resultingSaved,
      resultingProgress: computeGoalProgress(
        savedMinor: resultingSaved,
        targetMinor: targetMinor,
        currency: goalCurrency,
      ),
    );
  }

  @override
  GoalProgressDto replayGoalLedger({
    required String goalId,
    required int targetMinor,
    required CurrencyDto goalCurrency,
    required List<LedgerEntryDto> entries,
  }) {
    var saved = 0;
    for (final entry in entries) {
      if (entry.kind == TransactionKindDto.deposit) {
        saved += entry.amountMinor;
      } else {
        saved -= entry.amountMinor;
      }
      if (saved < 0) {
        throw const GoalValidationException(
          'Нельзя забрать больше накопленного',
        );
      }
    }
    return computeGoalProgress(
      savedMinor: saved,
      targetMinor: targetMinor,
      currency: goalCurrency,
    );
  }

  @override
  ReversalPlanDto planTransactionReversal({
    required String goalId,
    required int targetMinor,
    required CurrencyDto goalCurrency,
    required List<LedgerEntryDto> entries,
    required String targetTransactionId,
  }) {
    final target = entries.firstWhere(
      (e) => e.id == targetTransactionId,
      orElse: () =>
          throw const GoalValidationException('Операция для отмены не найдена'),
    );
    if (target.reversedTransactionId != null) {
      throw const GoalValidationException(
        'Корректирующую запись нельзя отменить повторно',
      );
    }
    if (entries.any((e) => e.reversedTransactionId == targetTransactionId)) {
      throw const GoalValidationException('Эта операция уже была отменена');
    }
    final current = replayGoalLedger(
      goalId: goalId,
      targetMinor: targetMinor,
      goalCurrency: goalCurrency,
      entries: entries,
    );
    final reversalKind = target.kind == TransactionKindDto.deposit
        ? TransactionKindDto.withdrawal
        : TransactionKindDto.deposit;
    final resultingSaved = reversalKind == TransactionKindDto.deposit
        ? current.savedMinor + target.amountMinor
        : current.savedMinor - target.amountMinor;
    if (resultingSaved < 0) {
      throw const GoalValidationException('Нельзя забрать больше накопленного');
    }
    return ReversalPlanDto(
      reversalKind: reversalKind,
      amountMinor: target.amountMinor,
      currency: goalCurrency,
      targetTransactionId: targetTransactionId,
      resultingSavedMinor: resultingSaved,
      resultingProgress: computeGoalProgress(
        savedMinor: resultingSaved,
        targetMinor: targetMinor,
        currency: goalCurrency,
      ),
    );
  }

  @override
  List<RatePairDto> buildCbuRatePairs({
    required String usdToUzs,
    required String eurToUzs,
  }) {
    return const <RatePairDto>[];
  }

  @override
  RatePairDto buildCbuQuotedRatePair({
    required CurrencyDto source,
    required CurrencyDto target,
    required String sourceRate,
    required int sourceNominal,
    required String targetRate,
    required int targetNominal,
  }) => throw UnimplementedError();

  @override
  int convertMinorAmount({
    required int amountMinor,
    required CurrencyDto sourceCurrency,
    required CurrencyDto targetCurrency,
    required int rateNumerator,
    required int rateDenominator,
  }) {
    if (sourceCurrency == targetCurrency) {
      return amountMinor;
    }
    return ((amountMinor * rateNumerator) + (rateDenominator ~/ 2)) ~/
        rateDenominator;
  }

  @override
  ConvertedGoalDisplayDto convertGoalDisplay({
    required int savedMinor,
    required int targetMinor,
    required int remainingMinor,
    required int overfundedMinor,
    required CurrencyDto goalCurrency,
    required CurrencyDto displayCurrency,
    required int rateNumerator,
    required int rateDenominator,
  }) {
    return ConvertedGoalDisplayDto(
      displayCurrency: displayCurrency,
      savedMinor: convertMinorAmount(
        amountMinor: savedMinor,
        sourceCurrency: goalCurrency,
        targetCurrency: displayCurrency,
        rateNumerator: rateNumerator,
        rateDenominator: rateDenominator,
      ),
      targetMinor: convertMinorAmount(
        amountMinor: targetMinor,
        sourceCurrency: goalCurrency,
        targetCurrency: displayCurrency,
        rateNumerator: rateNumerator,
        rateDenominator: rateDenominator,
      ),
      remainingMinor: convertMinorAmount(
        amountMinor: remainingMinor,
        sourceCurrency: goalCurrency,
        targetCurrency: displayCurrency,
        rateNumerator: rateNumerator,
        rateDenominator: rateDenominator,
      ),
      overfundedMinor: convertMinorAmount(
        amountMinor: overfundedMinor,
        sourceCurrency: goalCurrency,
        targetCurrency: displayCurrency,
        rateNumerator: rateNumerator,
        rateDenominator: rateDenominator,
      ),
      rateDisplay:
          '1 ${goalCurrency.name.toUpperCase()} = 1 ${displayCurrency.name.toUpperCase()}',
    );
  }

  @override
  ValidatedCrossCurrencyDepositDto validateCrossCurrencyDeposit({
    required String rawAmount,
    required CurrencyDto originalCurrency,
    required CurrencyDto goalCurrency,
    required int currentSavedMinor,
    required int targetMinor,
    required int rateNumerator,
    required int rateDenominator,
    String? rawNote,
  }) {
    final originalMinor = parseTargetAmount(rawAmount, originalCurrency);
    final convertedMinor = convertMinorAmount(
      amountMinor: originalMinor,
      sourceCurrency: originalCurrency,
      targetCurrency: goalCurrency,
      rateNumerator: rateNumerator,
      rateDenominator: rateDenominator,
    );
    final resultingSaved = currentSavedMinor + convertedMinor;
    final normalizedNote = rawNote?.trim();
    return ValidatedCrossCurrencyDepositDto(
      originalAmountMinor: originalMinor,
      originalCurrency: originalCurrency,
      convertedAmountMinor: convertedMinor,
      goalCurrency: goalCurrency,
      rateNumerator: rateNumerator,
      rateDenominator: rateDenominator,
      rateDisplay:
          '1 ${originalCurrency.name.toUpperCase()} = 1 ${goalCurrency.name.toUpperCase()}',
      normalizedNote: (normalizedNote == null || normalizedNote.isEmpty)
          ? null
          : normalizedNote,
      resultingSavedMinor: resultingSaved,
      resultingProgress: computeGoalProgress(
        savedMinor: resultingSaved,
        targetMinor: targetMinor,
        currency: goalCurrency,
      ),
    );
  }

  @override
  ValidatedCrossCurrencyTransactionDto validateCrossCurrencyTransaction({
    required TransactionKindDto kind,
    required String rawAmount,
    required CurrencyDto originalCurrency,
    required CurrencyDto goalCurrency,
    required int currentSavedMinor,
    required int targetMinor,
    required int rateNumerator,
    required int rateDenominator,
    String? rawNote,
  }) {
    final deposit = validateCrossCurrencyDeposit(
      rawAmount: rawAmount,
      originalCurrency: originalCurrency,
      goalCurrency: goalCurrency,
      currentSavedMinor: currentSavedMinor,
      targetMinor: targetMinor,
      rateNumerator: rateNumerator,
      rateDenominator: rateDenominator,
      rawNote: rawNote,
    );
    final converted = deposit.convertedAmountMinor;
    final isDeposit = kind == TransactionKindDto.deposit;
    if (!isDeposit && converted > currentSavedMinor) {
      throw const GoalValidationException('Нельзя забрать больше накопленного');
    }
    final resultingSaved = isDeposit
        ? currentSavedMinor + converted
        : currentSavedMinor - converted;
    return ValidatedCrossCurrencyTransactionDto(
      kind: kind,
      originalAmountMinor: deposit.originalAmountMinor,
      originalCurrency: originalCurrency,
      convertedAmountMinor: converted,
      goalCurrency: goalCurrency,
      rateNumerator: rateNumerator,
      rateDenominator: rateDenominator,
      rateDisplay: deposit.rateDisplay,
      normalizedNote: deposit.normalizedNote,
      resultingSavedMinor: resultingSaved,
      resultingProgress: computeGoalProgress(
        savedMinor: resultingSaved,
        targetMinor: targetMinor,
        currency: goalCurrency,
      ),
    );
  }

  @override
  String engineVersion() => '0.1.0';
}

class _NoopImagePicker implements GoalImagePicker {
  const _NoopImagePicker();

  @override
  Future<String?> pickImagePath() async => null;
}

Future<void> _configureViewport(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  const fakeEngine = _FakeSavingsEngine();
  const noopPicker = _NoopImagePicker();

  group('Stage 02 HomeScreen: Empty State & Isolated Demo Preview', () {
    testWidgets(
      'renders Empty State when 0 goals exist and toggles isolated Demo Preview',
      (WidgetTester tester) async {
        await _configureViewport(tester, const Size(390, 844));
        await tester.pumpWidget(
          const NexusPigApp(engine: fakeEngine, imagePicker: noopPicker),
        );
        await tester.pumpAndSettle();

        expect(find.byType(NexusPigLogo), findsOneWidget);
        expect(find.byType(HomeHeader), findsOneWidget);
        expect(find.byType(PiggyBankVisualizer), findsOneWidget);
        expect(find.byType(NexusBottomNavBar), findsOneWidget);

        expect(find.text('NEXUS PIG'), findsOneWidget);
        expect(find.text('Save smarter. Dream bigger.'), findsOneWidget);
        expect(find.text('Создайте первую цель'), findsOneWidget);
        expect(find.text('0 целей'), findsOneWidget);
        expect(find.text('Создать цель'), findsOneWidget);
        expect(find.text('Посмотреть демо-пример'), findsOneWidget);

        // Open isolated demo preview.
        await tester.ensureVisible(find.text('Посмотреть демо-пример'));
        await tester.tap(find.text('Посмотреть демо-пример'));
        await tester.pumpAndSettle();

        expect(find.text('Демо-предпросмотр · Не сохранено'), findsOneWidget);
        expect(find.byType(FeaturedGoalCard), findsOneWidget);
        expect(find.byType(PixelProductArtwork), findsOneWidget);
        expect(find.text('Google Pixel 11 Pro'), findsOneWidget);
        expect(find.text('4 250 000'), findsOneWidget);
        expect(find.text('UZS'), findsOneWidget);
        expect(find.text('Цель 17 000 000 UZS'), findsOneWidget);
        expect(find.text('12 750 000 UZS'), findsOneWidget);
        expect(find.text('25%'), findsNWidgets(2));

        // Добавить деньги in Demo Preview opens honest demo-mode sheet.
        await tester.ensureVisible(find.text('Добавить деньги'));
        await tester.tap(find.text('Добавить деньги'));
        await tester.pumpAndSettle();
        expect(find.text('Демо-режим · Без сохранения'), findsOneWidget);
        expect(
          find.text('Пополнение доступно для ваших целей'),
          findsOneWidget,
        );
        await tester.tap(find.text('Понятно'));
        await tester.pumpAndSettle();

        // Closing demo preview returns cleanly to Empty State.
        await tester.ensureVisible(find.text('Закрыть'));
        await tester.tap(find.text('Закрыть'));
        await tester.pumpAndSettle();
        expect(find.text('Создайте первую цель'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Stage 02 Goal Studio & Goals Screen flow', () {
    testWidgets(
      'creates a real goal via Goal Studio, updates Home, and manages it in Goals tab',
      (WidgetTester tester) async {
        await _configureViewport(tester, const Size(390, 844));
        await tester.pumpWidget(
          const NexusPigApp(engine: fakeEngine, imagePicker: noopPicker),
        );
        await tester.pumpAndSettle();

        // Open Goal Studio from Empty State CTA.
        await tester.ensureVisible(find.text('Создать цель'));
        await tester.tap(find.text('Создать цель'));
        await tester.pumpAndSettle();

        expect(find.byType(GoalStudioScreen), findsOneWidget);
        expect(find.text('Новая цель'), findsOneWidget);

        // The empty form shows no examples and no error until submission.
        expect(find.text('Google Pixel 11 Pro'), findsNothing);
        expect(
          find.text('Введите название цели, например: На отпуск'),
          findsNothing,
        );

        // Submit empty form -> inline name error, form stays open.
        await tester.tap(find.text('Создать цель'));
        await tester.pumpAndSettle();
        expect(
          find.text('Введите название цели, например: На отпуск'),
          findsOneWidget,
        );

        // Enter valid name & target amount (UZS).
        final fields = find.byType(TextFormField);
        await tester.enterText(fields.at(0), 'Google Pixel 11 Pro');
        await tester.enterText(fields.at(1), '17 000 000');
        await tester.pumpAndSettle();

        expect(find.text('Цель 17 000 000 UZS · старт с 0'), findsOneWidget);

        await tester.tap(find.text('Создать цель'));
        await tester.pumpAndSettle();

        // Back on Home with real persisted goal (saved = 0, progress = 0%).
        expect(find.byType(GoalStudioScreen), findsNothing);
        expect(find.text('Google Pixel 11 Pro'), findsOneWidget);
        expect(find.text('0'), findsOneWidget);
        expect(
          find.text('1 активная цель · из 17 000 000 UZS'),
          findsOneWidget,
        );
        expect(find.text('0%'), findsNWidgets(2));
        expect(find.text('Добавить деньги'), findsOneWidget);

        // Switch to Цели tab and verify goal appears there too.
        final navBar = find.byType(NexusBottomNavBar);
        await tester.tap(
          find.descendant(of: navBar, matching: find.text('Цели')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(GoalsScreen), findsOneWidget);
        expect(find.text('На главной'), findsOneWidget);
        expect(find.text('Изменить'), findsOneWidget);
        expect(find.text('Удалить'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('History and Settings open from navigation and the Home gear', (
      WidgetTester tester,
    ) async {
      await _configureViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        const NexusPigApp(engine: fakeEngine, imagePicker: noopPicker),
      );
      await tester.pumpAndSettle();

      final navBar = find.byType(NexusBottomNavBar);

      await tester.tap(
        find.descendant(of: navBar, matching: find.text('История')),
      );
      await tester.pumpAndSettle();
      expect(find.text('История недоступна'), findsOneWidget);
      await tester.tap(
        find.descendant(of: navBar, matching: find.text('Главная')),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(of: navBar, matching: find.text('Настройки')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);

      await tester.tap(
        find.descendant(of: navBar, matching: find.text('Главная')),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.byType(HomeHeader),
          matching: find.byIcon(Icons.tune_rounded),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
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
        await tester.pumpWidget(
          const NexusPigApp(engine: fakeEngine, imagePicker: noopPicker),
        );
        await tester.pumpAndSettle();

        expect(find.text('NEXUS PIG'), findsOneWidget);
        expect(find.text('Создайте первую цель'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Demo preview viewport check.
        await tester.ensureVisible(find.text('Посмотреть демо-пример'));
        await tester.tap(find.text('Посмотреть демо-пример'));
        await tester.pumpAndSettle();
        expect(find.text('Google Pixel 11 Pro'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Open Goal Studio viewport check.
        await tester.ensureVisible(find.text('Создать свою'));
        await tester.tap(find.text('Создать свою'));
        await tester.pumpAndSettle();
        expect(find.byType(GoalStudioScreen), findsOneWidget);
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
          data: MediaQueryData(size: Size(390, 844), disableAnimations: true),
          child: NexusPigApp(engine: fakeEngine, imagePicker: noopPicker),
        ),
      );
      await tester.pump();

      final opacities = tester.widgetList<Opacity>(find.byType(Opacity));
      expect(opacities, isNotEmpty);
      for (final opacity in opacities) {
        expect(opacity.opacity, 1.0);
      }

      expect(find.text('NEXUS PIG'), findsOneWidget);
      expect(find.text('Создайте первую цель'), findsOneWidget);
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
            child: NexusPigApp(engine: fakeEngine, imagePicker: noopPicker),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('NEXUS PIG'), findsOneWidget);
        expect(find.text('Создайте первую цель'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(find.text('Посмотреть демо-пример'));
        await tester.tap(find.text('Посмотреть демо-пример'));
        await tester.pumpAndSettle();
        expect(find.text('Google Pixel 11 Pro'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
