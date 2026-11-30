import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/local_goal_image_store.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/domain/deadline_input.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_picker.dart';
import 'package:nexus_pig/features/goals/presentation/goal_studio_screen.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';
import 'package:path/path.dart' as p;

const _nameError = 'Введите название цели, например: На отпуск';
const _dateError =
    'Неверная дата. Исправьте её или выберите дату в календаре либо готовых вариантах.';

class _NoImage implements GoalImagePicker {
  @override
  Future<String?> pickImagePath() async => null;
}

String _rustLibrary() {
  final name = Platform.isLinux
      ? 'libnexus_pig_core.so'
      : Platform.isMacOS
      ? 'libnexus_pig_core.dylib'
      : 'nexus_pig_core.dll';
  return '${Directory.current.path}/rust/target/debug/$name';
}

String _type(String typed) {
  var value = TextEditingValue.empty;
  const formatter = DeadlineInputFormatter();
  for (final char in typed.split('')) {
    final text = value.text + char;
    value = formatter.formatEditUpdate(
      value,
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      ),
    );
  }
  return value.text;
}

void main() {
  group('DeadlineInput', () {
    test('accepts only complete real Gregorian dates', () {
      expect(DeadlineInput.tryParse('17.07.2027'), DateTime.utc(2027, 7, 17));
      expect(DeadlineInput.tryParse(' 29.02.2028 '), DateTime.utc(2028, 2, 29));
      expect(DeadlineInput.tryParse('29.02.2000'), DateTime.utc(2000, 2, 29));
      expect(DeadlineInput.tryParse('31.12.2027'), DateTime.utc(2027, 12, 31));
      for (final invalid in [
        '31.02.2027',
        '29.02.2027',
        '29.02.1900',
        '31.04.2027',
        '32.12.2027',
        '12.13.2027',
        '00.07.2027',
        '17.00.2027',
        '1.7.27',
        '17.7.2027',
        '17.07.27',
        '17.07.202',
        '17.07.',
        '17/07/2027',
        '17.07.2027.',
        'abc',
        '',
      ]) {
        expect(DeadlineInput.tryParse(invalid), isNull, reason: invalid);
      }
    });

    test('formats with zero padding and round-trips', () {
      final date = DateTime.utc(2027, 1, 5);
      expect(DeadlineInput.format(date), '05.01.2027');
      expect(DeadlineInput.tryParse(DeadlineInput.format(date)), date);
    });

    test('typing digits adds separators but never rewrites typed dots', () {
      expect(_type('17072027'), '17.07.2027');
      expect(_type('1.7.27'), '1.7.27');
      expect(_type('17.07.2027'), '17.07.2027');
      expect(_type('17a'), '17.');
      expect(_type('170720271'), '17.07.2027');
    });
  });

  group('Goal Studio form', () {
    setUpAll(() async {
      await RustLib.init(externalLibrary: ExternalLibrary.open(_rustLibrary()));
      GoalsDatabase.ensurePlatformFactoryInitialized();
    });

    testWidgets('name and manual date validation, synchronisation, '
        'persistence and editing', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);

      var now = DateTime(2027, 3, 10, 12);
      late Directory folder;
      late String path;
      late GoalsDatabase db;
      late GoalsController controller;
      Future<void> open() async {
        db = await GoalsDatabase.open(customPath: path);
        controller = GoalsController(
          repository: SqliteGoalsRepository(db),
          imageStore: LocalGoalImageStore(baseDirectory: folder),
          engine: const RustSavingsEngine(),
          clock: () => now,
        );
        await controller.load();
      }

      await tester.runAsync(() async {
        folder = await Directory.systemTemp.createTemp('nexus_goal_form_');
        path = p.join(folder.path, 'goals.db');
        await open();
      });
      addTearDown(() async {
        await tester.runAsync(() async {
          controller.dispose();
          await db.close();
          await folder.delete(recursive: true);
        });
      });

      GoalStudioResult? result;
      Future<void> openStudio({SavingsGoal? existing}) async {
        result = null;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () async {
                    result = await Navigator.of(context).push(
                      MaterialPageRoute<GoalStudioResult>(
                        builder: (_) => GoalStudioScreen(
                          controller: controller,
                          imagePicker: _NoImage(),
                          existingGoal: existing,
                        ),
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
      }

      final fields = find.byType(TextFormField);
      final dateField = find.byKey(
        const ValueKey<String>('goal-deadline-calendar'),
      );
      Finder submit(String label) => find.widgetWithText(FilledButton, label);
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      String dateText() =>
          tester.widget<TextFormField>(fields.at(2)).controller!.text;

      Future<void> waitForResult() async {
        for (var i = 0; i < 150 && result == null; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pumpAndSettle();
        expect(result, isNotNull);
      }

      Future<void> submitAndWait(Finder button) async {
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pump();
        await waitForResult();
      }

      await openStudio();

      // A clean empty form: no examples, a neutral hint, no errors.
      for (final example in [
        'Google Pixel 11 Pro',
        'Игровой ПК',
        'Отпуск',
        'Новые наушники',
      ]) {
        expect(find.text(example), findsNothing);
      }
      expect(find.text('Например, Google Pixel 11 Pro'), findsNothing);
      expect(find.text('Введите название цели'), findsOneWidget);
      expect(find.text('Формат: ДД.ММ.ГГГГ'), findsOneWidget);
      expect(find.text('ДД.ММ.ГГГГ'), findsOneWidget);
      expect(find.text(_nameError), findsNothing);
      expect(find.text(_dateError), findsNothing);

      // Empty name only errors after an attempted save, then clears.
      await tap(submit('Создать цель'));
      expect(find.text(_nameError), findsOneWidget);
      await tester.enterText(fields.at(0), 'На отпуск');
      await tester.pumpAndSettle();
      expect(find.text(_nameError), findsNothing);
      await tester.enterText(fields.at(1), '5 000 000');
      await tester.pumpAndSettle();

      // Impossible and malformed dates are rejected, other inputs survive.
      for (final invalid in [
        '31.02.2027',
        '29.02.2027',
        '1.7.27',
        '12.13.2027',
      ]) {
        await tester.enterText(fields.at(2), invalid);
        await tap(submit('Создать цель'));
        expect(find.text(_dateError), findsOneWidget, reason: invalid);
        expect(dateText(), invalid);
        expect(find.text('На отпуск'), findsOneWidget);
        expect(find.text('5 000 000'), findsOneWidget);
        expect(result, isNull);
      }
      await tester.enterText(fields.at(2), '01.01.2027');
      await tap(submit('Создать цель'));
      expect(
        find.text('Дата уже прошла. Выберите сегодняшнюю или будущую дату.'),
        findsOneWidget,
      );

      // A preset replaces the text and clears the error.
      await tap(find.text('+6 мес'));
      expect(dateText(), '10.09.2027');
      expect(find.textContaining('Дата уже прошла'), findsNothing);

      // The calendar opens on that date and writes its choice back.
      await tap(dateField);
      final picker = find.byType(DatePickerDialog);
      await tap(find.descendant(of: picker, matching: find.text('20')));
      await tap(find.descendant(of: picker, matching: find.text('Выбрать')));
      expect(dateText(), '20.09.2027');

      // Clearing is a deliberate "no deadline".
      await tap(find.byKey(const ValueKey<String>('goal-deadline-clear')));
      expect(dateText(), isEmpty);

      // A typed valid date is the one saved.
      await tester.enterText(fields.at(2), '17.07.2027');
      await tester.pumpAndSettle();
      await submitAndWait(submit('Создать цель'));
      final created = result!.savedGoal!;
      expect(created.name, 'На отпуск');
      expect(created.deadline, DateTime.utc(2027, 7, 17));

      // Restart: the deadline persists.
      await tester.runAsync(() async {
        controller.dispose();
        await db.close();
        now = DateTime(2027, 8, 1, 9);
        await open();
      });
      final reloaded = controller.goals.single;
      expect(reloaded.deadline, DateTime.utc(2027, 7, 17));

      // Editing after the deadline passed: the unchanged date shows no error
      // and can be kept while other fields change.
      await openStudio(existing: reloaded);
      expect(dateText(), '17.07.2027');
      expect(find.text(_nameError), findsNothing);
      expect(find.textContaining('Дата уже прошла'), findsNothing);
      await tester.enterText(fields.at(0), 'На отпуск в Самарканд');
      await tester.pumpAndSettle();
      await submitAndWait(submit('Сохранить изменения'));
      expect(result!.savedGoal!.name, 'На отпуск в Самарканд');
      expect(result!.savedGoal!.deadline, DateTime.utc(2027, 7, 17));

      // Editing the past date to another past date is not allowed.
      await openStudio(existing: result!.savedGoal);
      await tester.enterText(fields.at(2), '18.07.2027');
      await tap(submit('Сохранить изменения'));
      expect(find.textContaining('Дата уже прошла'), findsOneWidget);
      expect(result, isNull);

      // Clearing the field saves a goal without a deadline.
      await tester.enterText(fields.at(2), '');
      await tester.pumpAndSettle();
      await submitAndWait(submit('Сохранить изменения'));
      expect(result!.savedGoal!.deadline, isNull);
      await tester.runAsync(() async {
        controller.dispose();
        await db.close();
        await open();
      });
      expect(controller.goals.single.deadline, isNull);
      expect(tester.takeException(), isNull);
    });
  });
}
