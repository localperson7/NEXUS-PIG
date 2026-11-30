import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/presentation/widgets/goal_artwork_slot.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/savings/domain/transactions_repository.dart';
import 'package:nexus_pig/src/rust/api/savings.dart'
    show
        CurrencyDto,
        GoalProgressDto,
        TransactionKindDto,
        ValidatedTransactionDto;

/// Opens the Stage 03 Savings Transaction bottom sheet for recording a deposit
/// or withdrawal against a real persisted goal.
Future<TransactionCommitResult?> showSavingsTransactionSheet({
  required BuildContext context,
  required GoalsController controller,
  required String initialGoalId,
  required TransactionKindDto initialKind,
}) {
  final duration = NexusMotion.resolve(context, NexusMotion.sheetOpen);
  return showModalBottomSheet<TransactionCommitResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: NexusColors.surface,
    barrierColor: Colors.black.withValues(alpha: 0.74),
    sheetAnimationStyle: AnimationStyle(
      duration: duration,
      reverseDuration: duration,
    ),
    builder: (sheetContext) => _SavingsTransactionSheetContent(
      controller: controller,
      initialGoalId: initialGoalId,
      initialKind: initialKind,
    ),
  );
}

class _SavingsTransactionSheetContent extends StatefulWidget {
  const _SavingsTransactionSheetContent({
    required this.controller,
    required this.initialGoalId,
    required this.initialKind,
  });

  final GoalsController controller;
  final String initialGoalId;
  final TransactionKindDto initialKind;

  @override
  State<_SavingsTransactionSheetContent> createState() =>
      _SavingsTransactionSheetContentState();
}

class _SavingsTransactionSheetContentState
    extends State<_SavingsTransactionSheetContent> {
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();
  final FocusNode _amountFocusNode = FocusNode();

  late String _selectedGoalId;
  late TransactionKindDto _selectedKind;
  String? _pendingIdempotencyKey;
  bool _isSubmitting = false;
  bool _hasAttemptedSubmit = false;
  String? _submitError;

  @override
  void initState() {
    super.initState();
    _selectedGoalId = widget.initialGoalId;
    _selectedKind = widget.initialKind;
    _amountController.addListener(_onInputChanged);
    _noteController.addListener(_onInputChanged);
  }

  @override
  void dispose() {
    _amountController.removeListener(_onInputChanged);
    _noteController.removeListener(_onInputChanged);
    _amountController.dispose();
    _noteController.dispose();
    _amountFocusNode.dispose();
    super.dispose();
  }

  void _onInputChanged() {
    if (!mounted) return;
    setState(() {
      _pendingIdempotencyKey = null;
      if (_submitError != null) {
        _submitError = null;
      }
    });
  }

  SavingsGoal? get _activeGoal {
    final goals = widget.controller.goals;
    if (goals.isEmpty) return null;
    for (final goal in goals) {
      if (goal.id == _selectedGoalId) {
        return goal;
      }
    }
    return goals.first;
  }

  (ValidatedTransactionDto?, String?) _evaluateLive(SavingsGoal goal) {
    final rawAmount = _amountController.text.trim();
    if (rawAmount.isEmpty) {
      return (null, null);
    }
    try {
      final validated = widget.controller.engine.validateTransaction(
        rawAmount: rawAmount,
        kind: _selectedKind,
        goalCurrency: goal.currency,
        requestedCurrency: goal.currency,
        currentSavedMinor: goal.savedMinor,
        targetMinor: goal.targetMinor,
        rawNote: _noteController.text,
      );
      return (validated, null);
    } on GoalValidationException catch (error) {
      return (null, error.message);
    }
  }

  void _setAmountMinor(int minorUnits, CurrencyDto currency) {
    if (_isSubmitting) return;
    final formatted = MoneyFormatter.formatTargetInputSeed(
      minorUnits,
      currency,
    );
    _amountController.text = formatted;
    _amountController.selection = TextSelection.collapsed(
      offset: formatted.length,
    );
    setState(() {
      _pendingIdempotencyKey = null;
      _submitError = null;
    });
  }

  Future<void> _submit(SavingsGoal goal) async {
    if (_isSubmitting) return;
    FocusScope.of(context).unfocus();

    setState(() {
      _hasAttemptedSubmit = true;
      _submitError = null;
    });

    final rawAmount = _amountController.text.trim();
    if (rawAmount.isEmpty) {
      setState(() => _submitError = 'Введите сумму операции.');
      return;
    }

    final (validated, validationError) = _evaluateLive(goal);
    if (validationError != null || validated == null) {
      setState(
        () => _submitError =
            validationError ?? 'Проверьте корректность введённой суммы.',
      );
      return;
    }

    _pendingIdempotencyKey ??= SavingsGoal.generateId();
    setState(() => _isSubmitting = true);

    try {
      final result = _selectedKind == TransactionKindDto.deposit
          ? await widget.controller.recordDeposit(
              goalId: goal.id,
              rawAmount: rawAmount,
              requestedCurrency: goal.currency,
              rawNote: _noteController.text,
              idempotencyKey: _pendingIdempotencyKey,
            )
          : await widget.controller.recordWithdrawal(
              goalId: goal.id,
              rawAmount: rawAmount,
              requestedCurrency: goal.currency,
              rawNote: _noteController.text,
              idempotencyKey: _pendingIdempotencyKey,
            );

      try {
        await HapticFeedback.lightImpact();
      } catch (_) {
        // Ignore haptic errors on desktop/headless platforms.
      }

      if (!mounted) return;
      Navigator.of(context).pop(result);
    } on GoalValidationException catch (error) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _submitError = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _submitError = 'Не удалось сохранить операцию. Попробуйте ещё раз.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final goal = _activeGoal;
    if (goal == null) {
      return const SizedBox.shrink();
    }

    final progress = widget.controller.progressForGoal(goal);
    final currencyCode = MoneyFormatter.currencyCode(goal.currency);
    final isDecimal = goal.currency != CurrencyDto.uzs;
    final isDeposit = _selectedKind == TransactionKindDto.deposit;
    final isWithdrawalBlocked = !isDeposit && goal.savedMinor == 0;
    final (liveValidated, liveError) = _evaluateLive(goal);
    final inlineError =
        _submitError ?? (_hasAttemptedSubmit || _amountController.text.isNotEmpty ? liveError : null);

    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final horizontalPadding = screenWidth >= 390
        ? NexusSpacing.xl
        : NexusSpacing.lg;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        physics: const BouncingScrollPhysics(),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                horizontalPadding,
                NexusSpacing.md,
                horizontalPadding,
                NexusSpacing.xl,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // Drag handle.
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: NexusColors.textMuted.withValues(alpha: 0.45),
                        borderRadius: NexusRadii.borderPill,
                      ),
                    ),
                  ),
                  const SizedBox(height: NexusSpacing.md),

                  // Mode switcher + 48x48 close button.
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: _TransactionModeControl(
                          selected: _selectedKind,
                          enabled: !_isSubmitting,
                          onChanged: (kind) {
                            if (kind == _selectedKind) return;
                            setState(() {
                              _selectedKind = kind;
                              _pendingIdempotencyKey = null;
                              _submitError = null;
                              _hasAttemptedSubmit = false;
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: NexusSpacing.xs),
                      SizedBox(
                        width: 48,
                        height: 48,
                        child: IconButton(
                          tooltip: 'Закрыть',
                          onPressed: _isSubmitting
                              ? null
                              : () => Navigator.of(context).pop(),
                          icon: const Icon(
                            Icons.close_rounded,
                            size: 20,
                            color: NexusColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: NexusSpacing.md),

                  // Goal context bar.
                  Container(
                    padding: const EdgeInsets.all(NexusSpacing.md),
                    decoration: BoxDecoration(
                      color: NexusColors.elevatedSurface,
                      borderRadius: const BorderRadius.all(Radius.circular(12)),
                      border: Border.all(color: NexusColors.hairline),
                    ),
                    child: Row(
                      children: <Widget>[
                        GoalArtworkSlot(
                          width: 38,
                          height: 44,
                          borderRadius: 8,
                          managedImageRef: goal.imagePath,
                          imageStore: widget.controller.imageStore,
                        ),
                        const SizedBox(width: NexusSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                goal.name,
                                style: NexusTypography.titleMedium,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  _goalStatusLine(goal, progress),
                                  style: NexusTypography.caption.copyWith(
                                    fontSize: 12,
                                    color: NexusColors.textSecondary,
                                    fontFeatures:
                                        NexusTypography.tabularFeatures,
                                  ),
                                  maxLines: 1,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Compact goal switcher when user has multiple goals.
                  if (widget.controller.goals.length > 1) ...<Widget>[
                    const SizedBox(height: NexusSpacing.sm),
                    SizedBox(
                      height: 34,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: widget.controller.goals.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(width: NexusSpacing.sm),
                        itemBuilder: (context, index) {
                          final item = widget.controller.goals[index];
                          final isSelected = item.id == goal.id;
                          return InkWell(
                            onTap: _isSubmitting
                                ? null
                                : () {
                                    if (item.id == _selectedGoalId) return;
                                    setState(() {
                                      _selectedGoalId = item.id;
                                      _pendingIdempotencyKey = null;
                                      _submitError = null;
                                    });
                                  },
                            borderRadius: const BorderRadius.all(
                              Radius.circular(8),
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? NexusColors.surfaceHighlight
                                    : NexusColors.background,
                                borderRadius: const BorderRadius.all(
                                  Radius.circular(8),
                                ),
                                border: Border.all(
                                  color: NexusColors.hairline,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  if (isSelected) ...<Widget>[
                                    Container(
                                      width: 5,
                                      height: 5,
                                      decoration: const BoxDecoration(
                                        color: NexusColors.textPrimary,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  Text(
                                    item.name,
                                    style: NexusTypography.caption.copyWith(
                                      fontSize: 12,
                                      color: isSelected
                                          ? NexusColors.textPrimary
                                          : NexusColors.textSecondary,
                                      fontWeight: isSelected
                                          ? FontWeight.w500
                                          : FontWeight.w400,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                  const SizedBox(height: NexusSpacing.lg),

                  // Amount label + format hint.
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      const Flexible(
                        child: Text(
                          'Сумма',
                          style: NexusTypography.sectionLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: NexusSpacing.sm),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            isDecimal ? 'До 2 знаков' : 'Целое число',
                            style: NexusTypography.monoMeta,
                            maxLines: 1,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: NexusSpacing.sm),

                  // Large tabular amount input.
                  TextFormField(
                    controller: _amountController,
                    focusNode: _amountFocusNode,
                    autofocus: !isWithdrawalBlocked,
                    enabled: !_isSubmitting && !isWithdrawalBlocked,
                    keyboardType: isDecimal
                        ? const TextInputType.numberWithOptions(decimal: true)
                        : TextInputType.number,
                    textInputAction: TextInputAction.next,
                    style: const TextStyle(
                      fontFamily: NexusTypography.sansFamily,
                      fontSize: 26,
                      fontWeight: FontWeight.w500,
                      color: NexusColors.textPrimary,
                      fontFeatures: NexusTypography.tabularFeatures,
                    ),
                    decoration: _inputDecoration(
                      hintText: isDecimal ? '100.00' : '500 000',
                      suffixText: currencyCode,
                      hasError: inlineError != null,
                      isDeposit: isDeposit,
                    ),
                  ),
                  const SizedBox(height: NexusSpacing.xs),

                  // Currency note.
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Только $currencyCode · Конвертация появится на Этапе 04',
                      style: NexusTypography.monoMeta.copyWith(fontSize: 11),
                      maxLines: 1,
                    ),
                  ),
                  const SizedBox(height: NexusSpacing.md),

                  // Quick amount chips or zero-balance withdrawal notice.
                  if (isWithdrawalBlocked)
                    Container(
                      padding: const EdgeInsets.all(NexusSpacing.md),
                      decoration: BoxDecoration(
                        color: NexusColors.background,
                        borderRadius: const BorderRadius.all(
                          Radius.circular(10),
                        ),
                        border: Border.all(color: NexusColors.hairline),
                      ),
                      child: const Text(
                        'В копилке пока 0 — сначала пополните цель',
                        style: NexusTypography.bodySmall,
                      ),
                    )
                  else
                    _buildQuickChips(goal, progress.remainingMinor, isDeposit),

                  // Live Rust preview or actionable inline error.
                  if (inlineError != null) ...<Widget>[
                    const SizedBox(height: NexusSpacing.md),
                    Text(
                      inlineError,
                      style: NexusTypography.bodySmall.copyWith(
                        color: NexusColors.error,
                      ),
                    ),
                  ] else if (liveValidated != null) ...<Widget>[
                    const SizedBox(height: NexusSpacing.md),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _formatLivePreview(liveValidated, goal.currency),
                        style: NexusTypography.monoAccent.copyWith(
                          color: !isDeposit
                              ? NexusColors.textSecondary
                              : liveValidated.resultingProgress.isCompleted
                                  ? NexusColors.brightAccent
                                  : NexusColors.primary,
                        ),
                        maxLines: 1,
                      ),
                    ),
                  ],
                  const SizedBox(height: NexusSpacing.lg),

                  // Optional note label + live runes counter.
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      const Flexible(
                        child: Text(
                          'Заметка',
                          style: NexusTypography.sectionLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: NexusSpacing.sm),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _noteController,
                        builder: (context, value, _) {
                          return Text(
                            '${value.text.runes.length}/120',
                            style: NexusTypography.monoMeta,
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: NexusSpacing.sm),
                  TextFormField(
                    controller: _noteController,
                    enabled: !_isSubmitting && !isWithdrawalBlocked,
                    maxLength: 120,
                    buildCounter:
                        (
                          context, {
                          required int currentLength,
                          required bool isFocused,
                          required int? maxLength,
                        }) => null,
                    textInputAction: TextInputAction.done,
                    textCapitalization: TextCapitalization.sentences,
                    style: NexusTypography.bodyMedium.copyWith(
                      color: NexusColors.textPrimary,
                    ),
                    onFieldSubmitted: (_) => _submit(goal),
                    decoration: _inputDecoration(
                      hintText: 'Например, зарплата или подарок',
                      hasError: false,
                      isDeposit: isDeposit,
                    ),
                  ),
                  const SizedBox(height: NexusSpacing.xl),

                  // Confirmation CTA.
                  PressableScale(
                    enabled: !_isSubmitting && !isWithdrawalBlocked,
                    child: SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: FilledButton(
                        style: isDeposit
                            ? FilledButton.styleFrom(
                                backgroundColor: NexusColors.ctaBackground,
                                foregroundColor: NexusColors.ctaForeground,
                                disabledBackgroundColor:
                                    NexusColors.surfaceHighlight,
                                disabledForegroundColor: NexusColors.textMuted,
                                minimumSize: const Size(double.infinity, 50),
                                shape: const RoundedRectangleBorder(
                                  borderRadius: BorderRadius.all(
                                    Radius.circular(12),
                                  ),
                                ),
                                textStyle: const TextStyle(
                                  fontFamily: NexusTypography.sansFamily,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                                elevation: 0,
                              )
                            : FilledButton.styleFrom(
                                backgroundColor: NexusColors.surfaceHighlight,
                                foregroundColor: NexusColors.textPrimary,
                                disabledBackgroundColor:
                                    NexusColors.elevatedSurface,
                                disabledForegroundColor: NexusColors.textMuted,
                                minimumSize: const Size(double.infinity, 50),
                                side: const BorderSide(
                                  color: NexusColors.hairline,
                                ),
                                shape: const RoundedRectangleBorder(
                                  borderRadius: BorderRadius.all(
                                    Radius.circular(12),
                                  ),
                                ),
                                textStyle: const TextStyle(
                                  fontFamily: NexusTypography.sansFamily,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                                elevation: 0,
                              ),
                        onPressed: (_isSubmitting || isWithdrawalBlocked)
                            ? null
                            : () => _submit(goal),
                        child: _isSubmitting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: NexusColors.textPrimary,
                                ),
                              )
                            : Text(
                                isDeposit
                                    ? 'Пополнить'
                                    : 'Забрать из копилки',
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQuickChips(
    SavingsGoal goal,
    int remainingMinor,
    bool isDeposit,
  ) {
    final chips = <(String, int)>[];

    if (isDeposit) {
      if (goal.currency == CurrencyDto.uzs) {
        chips.addAll(const <(String, int)>[
          ('100 000', 100000),
          ('500 000', 500000),
          ('1 000 000', 1000000),
        ]);
      } else {
        chips.addAll(const <(String, int)>[
          ('25', 2500),
          ('100', 10000),
          ('250', 25000),
        ]);
      }
      if (remainingMinor > 0) {
        chips.add(('До цели', remainingMinor));
      }
    } else {
      final quarter = goal.savedMinor ~/ 4;
      final half = goal.savedMinor ~/ 2;
      if (quarter > 0) {
        chips.add(('25%', quarter));
      }
      if (half > 0 && half != quarter) {
        chips.add(('50%', half));
      }
      if (goal.savedMinor > 0) {
        chips.add(('Всё', goal.savedMinor));
      }
    }

    return Wrap(
      spacing: NexusSpacing.sm,
      runSpacing: NexusSpacing.sm,
      children: chips.map((entry) {
        final label = entry.$1;
        final amountMinor = entry.$2;
        return InkWell(
          onTap: () => _setAmountMinor(amountMinor, goal.currency),
          borderRadius: const BorderRadius.all(Radius.circular(8)),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: NexusColors.elevatedSurface,
              borderRadius: const BorderRadius.all(Radius.circular(8)),
              border: Border.all(color: NexusColors.hairline),
            ),
            child: Text(
              label,
              style: NexusTypography.monoMeta.copyWith(
                color: NexusColors.textSecondary,
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  String _goalStatusLine(SavingsGoal goal, GoalProgressDto progress) {
    final savedText = MoneyFormatter.formatAmount(
      goal.savedMinor,
      goal.currency,
    );
    if (progress.isOverfunded) {
      final extra = MoneyFormatter.formatAmount(
        progress.overfundedMinor,
        goal.currency,
      );
      return 'Накоплено $savedText · сверх цели +$extra';
    }
    if (progress.isCompleted) {
      return 'Накоплено $savedText · цель достигнута';
    }
    final remaining = MoneyFormatter.formatAmount(
      progress.remainingMinor,
      goal.currency,
    );
    return 'Накоплено $savedText · осталось $remaining';
  }

  String _formatLivePreview(
    ValidatedTransactionDto validated,
    CurrencyDto currency,
  ) {
    final progress = validated.resultingProgress;
    if (progress.isOverfunded) {
      final extra = MoneyFormatter.formatAmount(
        progress.overfundedMinor,
        currency,
      );
      final rawPct = MoneyFormatter.formatProgressBps(
        progress.rawProgressBps.toInt(),
      );
      return 'Сверх цели +$extra · $rawPct';
    }
    if (progress.isCompleted) {
      return 'Цель будет достигнута · 100%';
    }
    final afterSaved = MoneyFormatter.formatAmount(
      progress.savedMinor,
      currency,
    );
    final pct = MoneyFormatter.formatProgressBps(progress.clampedProgressBps);
    return 'После операции: $afterSaved · $pct';
  }

  InputDecoration _inputDecoration({
    required String hintText,
    String? suffixText,
    required bool hasError,
    required bool isDeposit,
  }) {
    final borderColor = hasError ? NexusColors.error : NexusColors.hairline;
    final focusedColor = hasError
        ? NexusColors.error
        : isDeposit
            ? NexusColors.primary
            : const Color(0x52F2F4F3);

    return InputDecoration(
      hintText: hintText,
      hintStyle: NexusTypography.bodyMedium.copyWith(
        color: NexusColors.textMuted,
      ),
      suffixText: suffixText,
      suffixStyle: NexusTypography.currencyTag,
      filled: true,
      fillColor: NexusColors.background,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: NexusSpacing.lg,
        vertical: 14,
      ),
      border: OutlineInputBorder(
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        borderSide: BorderSide(color: borderColor),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        borderSide: BorderSide(color: borderColor),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        borderSide: BorderSide(color: focusedColor, width: 1.2),
      ),
    );
  }
}

class _TransactionModeControl extends StatelessWidget {
  const _TransactionModeControl({
    required this.selected,
    required this.enabled,
    required this.onChanged,
  });

  final TransactionKindDto selected;
  final bool enabled;
  final ValueChanged<TransactionKindDto> onChanged;

  @override
  Widget build(BuildContext context) {
    final duration = NexusMotion.resolve(
      context,
      const Duration(milliseconds: 180),
    );
    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: NexusColors.background,
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        border: Border.all(color: NexusColors.hairline),
      ),
      child: Row(
        children: <Widget>[
          _buildSegment(
            label: 'Пополнить',
            kind: TransactionKindDto.deposit,
            duration: duration,
          ),
          _buildSegment(
            label: 'Забрать',
            kind: TransactionKindDto.withdrawal,
            duration: duration,
          ),
        ],
      ),
    );
  }

  Widget _buildSegment({
    required String label,
    required TransactionKindDto kind,
    required Duration duration,
  }) {
    final isSelected = selected == kind;
    return Expanded(
      child: Semantics(
        button: true,
        selected: isSelected,
        label: label,
        child: InkWell(
          onTap: enabled ? () => onChanged(kind) : null,
          borderRadius: const BorderRadius.all(Radius.circular(8)),
          child: AnimatedContainer(
            duration: duration,
            curve: NexusMotion.curve,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isSelected
                  ? NexusColors.surfaceHighlight
                  : Colors.transparent,
              borderRadius: const BorderRadius.all(Radius.circular(8)),
              border: isSelected
                  ? Border.all(color: NexusColors.hairline)
                  : null,
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: NexusTypography.bodySmall.copyWith(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w500 : FontWeight.w400,
                color: isSelected
                    ? (kind == TransactionKindDto.deposit
                          ? NexusColors.primary
                          : NexusColors.textPrimary)
                    : NexusColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
