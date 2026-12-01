import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/preferences/app_preferences.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/future_me/domain/future_me_letter.dart';
import 'package:nexus_pig/features/future_me/presentation/future_me_views.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/presentation/widgets/piggy_bank_visualizer.dart';
import 'package:nexus_pig/features/savings/domain/transactions_repository.dart';

const goalCelebrationDuration = Duration(milliseconds: 1600);

Future<void> showGoalCelebration(
  BuildContext context,
  TransactionCommitResult completion,
  GoalsController controller,
) async {
  if (!completion.reachedGoal) return;
  final duration = NexusMotion.resolveDecorative(
    context,
    const Duration(milliseconds: 160),
  );
  await Navigator.of(context).push<void>(
    PageRouteBuilder(
      settings: RouteSettings(
        name: 'goal-celebration/${completion.transaction.id}',
      ),
      transitionDuration: duration,
      reverseTransitionDuration: duration,
      pageBuilder: (context, animation, secondaryAnimation) =>
          GoalCelebration(completion: completion, controller: controller),
      transitionsBuilder: (context, animation, secondaryAnimation, child) =>
          FadeTransition(opacity: animation, child: child),
    ),
  );
}

class GoalCelebration extends StatefulWidget {
  const GoalCelebration({
    super.key,
    required this.completion,
    required this.controller,
  });

  final TransactionCommitResult completion;
  final GoalsController controller;

  @override
  State<GoalCelebration> createState() => _GoalCelebrationState();
}

class _GoalCelebrationState extends State<GoalCelebration>
    with SingleTickerProviderStateMixin {
  late final _sequence = AnimationController(
    vsync: this,
    duration: goalCelebrationDuration,
  );
  bool _started = false;
  bool _reading = false;
  bool _failedToRead = false;
  FutureMeLetter? _letter;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (NexusMotion.decorativeDisabled(context)) {
      _sequence.value = 1;
    } else if (!_started) {
      _sequence.forward();
    }
    if (!_started) unawaited(NexusHaptics.medium(context));
    _started = true;
  }

  @override
  void dispose() {
    _sequence.dispose();
    super.dispose();
  }

  Future<void> _reveal() async {
    if (_reading) return;
    setState(() {
      _reading = true;
      _failedToRead = false;
    });
    try {
      final letter = await widget.controller.revealFutureMe(
        widget.completion.updatedGoal.id,
      );
      if (!mounted) return;
      setState(() {
        _letter = letter;
        _failedToRead = letter == null;
      });
    } catch (_) {
      if (mounted) setState(() => _failedToRead = true);
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reducedMotion = NexusMotion.decorativeDisabled(context);
    final letter = _letter;
    return Scaffold(
      key: const ValueKey('goal-celebration'),
      backgroundColor: context.nexusColors.background,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(0, 8, 12, 0),
                    child: IconButton(
                      key: const ValueKey('celebration-close'),
                      tooltip: letter == null
                          ? 'Закрыть поздравление'
                          : 'Закрыть письмо',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      key: ValueKey(letter == null ? 'achievement' : 'letter'),
                      padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
                      child: letter == null
                          ? _buildAchievement(
                              context,
                              constraints.maxHeight,
                              reducedMotion,
                            )
                          : _buildLetter(letter, reducedMotion),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLetter(FutureMeLetter letter, bool reducedMotion) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      builder: (context, opacity, child) =>
          Opacity(opacity: opacity, alwaysIncludeSemantics: true, child: child),
      child: FutureMeLetterContent(
        goalName: widget.completion.updatedGoal.name,
        letter: letter,
      ),
    );
  }

  Widget _buildAchievement(
    BuildContext context,
    double viewportHeight,
    bool reducedMotion,
  ) {
    final progress = widget.completion.progress;
    final pigHeight = (MediaQuery.sizeOf(context).height * 0.26).clamp(
      158.0,
      230.0,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: (viewportHeight - 40).clamp(0, double.infinity),
      ),
      child: Center(
        child: AnimatedBuilder(
          animation: _sequence,
          builder: (context, details) {
            final reveal = const Interval(
              0.64,
              0.95,
              curve: Curves.easeOutCubic,
            ).transform(_sequence.value);
            final sweep = const Interval(
              0.58,
              0.83,
              curve: Curves.easeInOut,
            ).transform(_sequence.value);
            final actionsReady = reveal >= 0.85;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ExcludeSemantics(
                  child: PiggyBankVisualizer(
                    key: const ValueKey('celebration-pig'),
                    height: pigHeight,
                    initialFillBps:
                        widget.completion.previousProgress!.clampedProgressBps,
                    clampedProgressBps: progress.clampedProgressBps,
                    rawProgressBps: progress.rawProgressBps.toInt(),
                    isCompleted: true,
                    isOverfunded: progress.isOverfunded,
                    achievementSweep: reducedMotion ? null : sweep,
                  ),
                ),
                const SizedBox(height: 20),
                IgnorePointer(
                  ignoring: !actionsReady,
                  child: ExcludeFocus(
                    excluding: !actionsReady,
                    child: Opacity(
                      alwaysIncludeSemantics: true,
                      opacity: reveal,
                      child: Transform.translate(
                        offset: Offset(0, 8 * (1 - reveal)),
                        child: details,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
          child: _buildDetails(context),
        ),
      ),
    );
  }

  Widget _buildDetails(BuildContext context) {
    final goal = widget.completion.updatedGoal;
    final progress = widget.completion.progress;
    final hasLetter = goal.futureMe != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          liveRegion: true,
          child: Text(
            'Цель достигнута!',
            key: const ValueKey('celebration-title'),
            textAlign: TextAlign.center,
            style: context.nexusType.headlineMedium.copyWith(fontSize: 29),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          goal.name,
          textAlign: TextAlign.center,
          style: context.nexusType.titleMedium,
        ),
        const SizedBox(height: 16),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            MoneyFormatter.formatAmount(progress.savedMinor.toInt(), progress.currency),
            maxLines: 1,
            style: context.nexusType.displayAmount.copyWith(
              fontSize: 28,
              color: context.nexusColors.primary,
            ),
          ),
        ),
        if (progress.isOverfunded) ...[
          const SizedBox(height: 4),
          Text(
            'Сверх цели +${MoneyFormatter.formatAmount(progress.overfundedMinor.toInt(), progress.currency)}',
            textAlign: TextAlign.center,
            style: context.nexusType.bodyMedium,
          ),
        ],
        if (_failedToRead) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              'Не удалось открыть письмо',
              textAlign: TextAlign.center,
              style: context.nexusType.bodySmall.copyWith(
                color: context.nexusColors.error,
              ),
            ),
          ),
        ],
        const SizedBox(height: 24),
        if (hasLetter) ...[
          FilledButton.icon(
            key: const ValueKey('celebration-reveal'),
            onPressed: _reading ? null : _reveal,
            icon: const Icon(Icons.mail_outline_rounded, size: 18),
            label: Text(_reading ? 'Открываем письмо…' : 'Открыть письмо себе'),
          ),
          const SizedBox(height: 8),
          TextButton(
            key: const ValueKey('celebration-done'),
            onPressed: () => Navigator.pop(context),
            child: const Text('Позже'),
          ),
        ] else
          FilledButton(
            key: const ValueKey('celebration-done'),
            onPressed: () => Navigator.pop(context),
            child: const Text('Готово'),
          ),
      ],
    );
  }
}
