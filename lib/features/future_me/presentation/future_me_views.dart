import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/future_me/domain/future_me_letter.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';

Future<FutureMeEdit?> showFutureMeEditor(
  BuildContext context, {
  required String initialText,
  required bool goalCompleted,
}) => showModalBottomSheet<FutureMeEdit>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  sheetAnimationStyle: NexusMotion.decorativeDisabled(context)
      ? AnimationStyle.noAnimation
      : null,
  builder: (_) =>
      _FutureMeEditor(initialText: initialText, goalCompleted: goalCompleted),
);

class _FutureMeEditor extends StatefulWidget {
  const _FutureMeEditor({
    required this.initialText,
    required this.goalCompleted,
  });

  final String initialText;
  final bool goalCompleted;

  @override
  State<_FutureMeEditor> createState() => _FutureMeEditorState();
}

class _FutureMeEditorState extends State<_FutureMeEditor> {
  late final _text = TextEditingController(text: widget.initialText);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      'Письмо себе в будущее',
                      style: context.nexusType.headlineMedium,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Отмена',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              widget.goalCompleted
                  ? 'Цель уже достигнута. Новое письмо можно открыть сразу после сохранения цели.'
                  : 'Вы сможете открыть письмо, когда накопите нужную сумму.',
              style: context.nexusType.bodySmall,
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('future-me-text'),
              controller: _text,
              autofocus: true,
              minLines: 4,
              maxLines: 7,
              maxLength: FutureMeLetter.maxLength,
              textCapitalization: TextCapitalization.sentences,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              style: context.nexusType.bodyMedium.copyWith(
                color: context.nexusColors.textPrimary,
              ),
              decoration: InputDecoration(
                labelText: 'Текст письма',
                alignLabelWithHint: true,
                hintText: 'Привет, будущий я…',
                filled: true,
                fillColor: context.nexusColors.background,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Изменения запишутся вместе с сохранением цели.',
              style: context.nexusType.bodySmall,
            ),
            const SizedBox(height: 12),
            ValueListenableBuilder(
              valueListenable: _text,
              builder: (context, value, _) => Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 4,
                children: [
                  TextButton(
                    onPressed: value.text.isEmpty ? null : _text.clear,
                    child: const Text('Очистить'),
                  ),
                  TextButton(
                    key: const ValueKey('future-me-editor-save'),
                    onPressed: () {
                      final body = _text.text.trim();
                      Navigator.pop(
                        context,
                        FutureMeEdit(body.isEmpty ? null : body),
                      );
                    },
                    child: const Text('Сохранить письмо'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<void> openFutureMeLetter(
  BuildContext context,
  GoalsController controller,
  SavingsGoal goal,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  sheetAnimationStyle: NexusMotion.decorativeDisabled(context)
      ? AnimationStyle.noAnimation
      : null,
  builder: (_) => _FutureMeReader(controller: controller, goal: goal),
);

class _FutureMeReader extends StatefulWidget {
  const _FutureMeReader({required this.controller, required this.goal});

  final GoalsController controller;
  final SavingsGoal goal;

  @override
  State<_FutureMeReader> createState() => _FutureMeReaderState();
}

class _FutureMeReaderState extends State<_FutureMeReader> {
  late final _letter = widget.controller.revealFutureMe(widget.goal.id);

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _letter,
    builder: (context, snapshot) {
      return FractionallySizedBox(
        heightFactor: 0.85,
        child: SafeArea(
          top: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 12, 0),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: IconButton(
                    tooltip: 'Закрыть письмо',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  child: switch (snapshot.connectionState) {
                    ConnectionState.done when snapshot.hasData =>
                      FutureMeLetterContent(
                        goalName: widget.goal.name,
                        letter: snapshot.data!,
                      ),
                    ConnectionState.done => Text(
                      snapshot.hasError
                          ? 'Не удалось открыть письмо'
                          : 'Письмо пока недоступно',
                      style: context.nexusType.bodyMedium,
                    ),
                    _ => Text(
                      'Открываем письмо…',
                      style: context.nexusType.bodyMedium,
                    ),
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class FutureMeLetterContent extends StatelessWidget {
  const FutureMeLetterContent({
    super.key,
    required this.goalName,
    required this.letter,
  });

  final String goalName;
  final FutureMeLetter letter;

  @override
  Widget build(BuildContext context) => Column(
    key: const ValueKey('future-me-revealed'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(
        Icons.mark_email_read_outlined,
        size: 28,
        color: context.nexusColors.primary,
      ),
      const SizedBox(height: 16),
      Semantics(
        header: true,
        child: Text(
          'Письмо себе в будущее',
          style: context.nexusType.headlineMedium.copyWith(fontSize: 24),
        ),
      ),
      const SizedBox(height: 8),
      Text(goalName, style: context.nexusType.titleMedium),
      const SizedBox(height: 4),
      Text(
        'Написано ${MoneyFormatter.formatDeadlineRu(letter.createdAt.toLocal())}',
        style: context.nexusType.bodySmall,
      ),
      const SizedBox(height: 16),
      const Divider(),
      const SizedBox(height: 16),
      SelectableText(
        letter.body,
        style: context.nexusType.bodyMedium.copyWith(
          color: context.nexusColors.textPrimary,
          fontSize: 16,
          height: 1.65,
        ),
      ),
    ],
  );
}
