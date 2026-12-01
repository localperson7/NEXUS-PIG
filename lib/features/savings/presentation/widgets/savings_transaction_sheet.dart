import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/preferences/app_preferences.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/exchange/presentation/widgets/display_currency_selector.dart';
import 'package:nexus_pig/features/exchange/presentation/widgets/exchange_rate_status_banner.dart';
import 'package:nexus_pig/features/exchange/state/exchange_rate_controller.dart';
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
        ValidatedCrossCurrencyTransactionDto,
        ValidatedTransactionDto;

/// Opens the Stage 04 Savings Transaction bottom sheet for recording a
/// same-currency deposit, cross-currency deposit (with locked historical rate
/// snapshot), or same-currency withdrawal.
Future<TransactionCommitResult?> showSavingsTransactionSheet({
  required BuildContext context,
  required GoalsController controller,
  required ExchangeRateController exchangeRateController,
  required String initialGoalId,
  required TransactionKindDto initialKind,
  bool deferFeaturedRotation = false,
}) {
  final duration = NexusMotion.resolve(context, NexusMotion.sheetOpen);
  return showModalBottomSheet<TransactionCommitResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.nexusColors.surface,
    barrierColor: Colors.black.withValues(alpha: 0.74),
    sheetAnimationStyle: AnimationStyle(
      duration: duration,
      reverseDuration: duration,
    ),
    builder: (sheetContext) => _SavingsTransactionSheetContent(
      controller: controller,
      exchangeRateController: exchangeRateController,
      initialGoalId: initialGoalId,
      initialKind: initialKind,
      deferFeaturedRotation: deferFeaturedRotation,
    ),
  );
}

class _SavingsTransactionSheetContent extends StatefulWidget {
  const _SavingsTransactionSheetContent({
    required this.controller,
    required this.exchangeRateController,
    required this.initialGoalId,
    required this.initialKind,
    required this.deferFeaturedRotation,
  });

  final GoalsController controller;
  final ExchangeRateController exchangeRateController;
  final String initialGoalId;
  final TransactionKindDto initialKind;
  final bool deferFeaturedRotation;

  @override
  State<_SavingsTransactionSheetContent> createState() =>
      _SavingsTransactionSheetContentState();
}

class _SavingsTransactionSheetContentState
    extends State<_SavingsTransactionSheetContent> {
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();
  final FocusNode _amountFocusNode = FocusNode();
  final FocusNode _noteFocusNode = FocusNode();

  late String _selectedGoalId;
  late TransactionKindDto _selectedKind;
  late CurrencyDto _contributionCurrency;
  bool _staleRateConfirmed = false;
  String? _pendingIdempotencyKey;
  bool _isSubmitting = false;
  bool _hasAttemptedSubmit = false;
  String? _submitError;

  @override
  void initState() {
    super.initState();
    _selectedGoalId = widget.initialGoalId;
    _selectedKind = widget.initialKind;
    _contributionCurrency = _activeGoal?.currency ?? CurrencyDto.uzs;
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
    _noteFocusNode.dispose();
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

  (ValidatedTransactionDto?, String?) _evaluateSameCurrencyLive(
    SavingsGoal goal,
  ) {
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

  (ValidatedCrossCurrencyTransactionDto?, String?) _evaluateCrossCurrencyLive(
    SavingsGoal goal,
    ExchangeRateSnapshot snapshot,
  ) {
    final rawAmount = _amountController.text.trim();
    if (rawAmount.isEmpty) {
      return (null, null);
    }
    try {
      final validated = widget.controller.engine
          .validateCrossCurrencyTransaction(
            kind: _selectedKind,
            rawAmount: rawAmount,
            originalCurrency: _contributionCurrency,
            goalCurrency: goal.currency,
            currentSavedMinor: goal.savedMinor,
            targetMinor: goal.targetMinor,
            rateNumerator: snapshot.rateNumerator,
            rateDenominator: snapshot.rateDenominator,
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

    final isDeposit = _selectedKind == TransactionKindDto.deposit;
    final isCrossCurrency = _contributionCurrency != goal.currency;

    ExchangeRateSnapshot? crossSnapshot;
    if (isCrossCurrency) {
      crossSnapshot = widget.exchangeRateController.rateFor(
        _contributionCurrency,
        goal.currency,
      );
      if (crossSnapshot == null) {
        setState(
          () => _submitError =
              'Курс для выбранной валюты недоступен. Обновите курсы.',
        );
        return;
      }
      final freshness = widget.exchangeRateController.freshnessFor(
        _contributionCurrency,
        goal.currency,
      );
      if (freshness == RateFreshness.stale && !_staleRateConfirmed) {
        setState(
          () => _submitError = isDeposit
              ? 'Подтвердите зачисление по устаревшему курсу.'
              : 'Подтвердите снятие по устаревшему курсу.',
        );
        return;
      }
      final (validated, validationError) = _evaluateCrossCurrencyLive(
        goal,
        crossSnapshot,
      );
      if (validationError != null || validated == null) {
        setState(
          () => _submitError =
              validationError ?? 'Проверьте корректность введённой суммы.',
        );
        return;
      }
    } else {
      final (validated, validationError) = _evaluateSameCurrencyLive(goal);
      if (validationError != null || validated == null) {
        setState(
          () => _submitError =
              validationError ?? 'Проверьте корректность введённой суммы.',
        );
        return;
      }
    }

    _pendingIdempotencyKey ??= SavingsGoal.generateId();
    setState(() => _isSubmitting = true);

    try {
      final TransactionCommitResult result;
      if (isCrossCurrency) {
        result = await widget.controller.recordCrossCurrencyTransaction(
          kind: _selectedKind,
          goalId: goal.id,
          rawAmount: rawAmount,
          originalCurrency: _contributionCurrency,
          rateSnapshot: crossSnapshot!,
          rawNote: _noteController.text,
          idempotencyKey: _pendingIdempotencyKey,
          deferFeaturedRotation: isDeposit && widget.deferFeaturedRotation,
        );
      } else if (isDeposit) {
        result = await widget.controller.recordDeposit(
          goalId: goal.id,
          rawAmount: rawAmount,
          requestedCurrency: goal.currency,
          rawNote: _noteController.text,
          idempotencyKey: _pendingIdempotencyKey,
          deferFeaturedRotation: widget.deferFeaturedRotation,
        );
      } else {
        result = await widget.controller.recordWithdrawal(
          goalId: goal.id,
          rawAmount: rawAmount,
          requestedCurrency: goal.currency,
          rawNote: _noteController.text,
          idempotencyKey: _pendingIdempotencyKey,
        );
      }

      if (!mounted) return;
      await NexusHaptics.light(context);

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
    return ListenableBuilder(
      listenable: widget.exchangeRateController,
      builder: (context, _) {
        final goal = _activeGoal;
        if (goal == null) {
          return const SizedBox.shrink();
        }

        final progress = widget.controller.progressForGoal(goal);
        final isDeposit = _selectedKind == TransactionKindDto.deposit;
        final activeCurrency = _contributionCurrency;
        final activeCode = MoneyFormatter.currencyCode(activeCurrency);
        final goalCode = MoneyFormatter.currencyCode(goal.currency);
        final isDecimal = activeCurrency != CurrencyDto.uzs;
        final isCrossCurrency = _contributionCurrency != goal.currency;
        final isWithdrawalBlocked = !isDeposit && goal.savedMinor == 0;

        final ExchangeRateSnapshot? crossSnapshot = isCrossCurrency
            ? widget.exchangeRateController.rateFor(
                _contributionCurrency,
                goal.currency,
              )
            : null;
        final RateFreshness crossFreshness = isCrossCurrency
            ? widget.exchangeRateController.freshnessFor(
                _contributionCurrency,
                goal.currency,
              )
            : RateFreshness.fresh;

        ValidatedTransactionDto? sameLive;
        ValidatedCrossCurrencyTransactionDto? crossLive;
        String? liveError;

        if (isCrossCurrency) {
          if (crossSnapshot != null) {
            final res = _evaluateCrossCurrencyLive(goal, crossSnapshot);
            crossLive = res.$1;
            liveError = res.$2;
          }
        } else {
          final res = _evaluateSameCurrencyLive(goal);
          sameLive = res.$1;
          liveError = res.$2;
        }

        final inlineError =
            _submitError ??
            (_hasAttemptedSubmit || _amountController.text.isNotEmpty
                ? liveError
                : null);

        final isCrossBlockedByMissingRate =
            isCrossCurrency && crossSnapshot == null;
        final isCrossBlockedByStale =
            isCrossCurrency &&
            crossFreshness == RateFreshness.stale &&
            !_staleRateConfirmed;
        final isSubmitDisabled =
            _isSubmitting ||
            isWithdrawalBlocked ||
            isCrossBlockedByMissingRate ||
            isCrossBlockedByStale;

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
                            color: context.nexusColors.textMuted.withValues(
                              alpha: 0.45,
                            ),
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
                                  _staleRateConfirmed = false;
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
                              icon: Icon(
                                Icons.close_rounded,
                                size: 20,
                                color: context.nexusColors.textSecondary,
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
                          color: context.nexusColors.elevatedSurface,
                          borderRadius: const BorderRadius.all(
                            Radius.circular(12),
                          ),
                          border: Border.all(
                            color: context.nexusColors.hairline,
                          ),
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
                                    style: context.nexusType.titleMedium,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      _goalStatusLine(goal, progress),
                                      style: context.nexusType.caption.copyWith(
                                        fontSize: 12,
                                        color:
                                            context.nexusColors.textSecondary,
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
                                          _contributionCurrency = item.currency;
                                          _staleRateConfirmed = false;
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
                                        ? context.nexusColors.surfaceHighlight
                                        : context.nexusColors.background,
                                    borderRadius: const BorderRadius.all(
                                      Radius.circular(8),
                                    ),
                                    border: Border.all(
                                      color: context.nexusColors.hairline,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      if (isSelected) ...<Widget>[
                                        Container(
                                          width: 5,
                                          height: 5,
                                          decoration: BoxDecoration(
                                            color:
                                                context.nexusColors.textPrimary,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                      ],
                                      Text(
                                        item.name,
                                        style: context.nexusType.caption
                                            .copyWith(
                                              fontSize: 12,
                                              color: isSelected
                                                  ? context
                                                        .nexusColors
                                                        .textPrimary
                                                  : context
                                                        .nexusColors
                                                        .textSecondary,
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

                      // Amount label + contribution currency selector (deposit) or hint (withdrawal).
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              'Сумма',
                              style: context.nexusType.sectionLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: NexusSpacing.sm),
                          DisplayCurrencySelector(
                            selectedCurrency: _contributionCurrency,
                            goalCurrency: goal.currency,
                            enabled: !_isSubmitting,
                            onSelected: (currency) {
                              if (currency == _contributionCurrency) return;
                              setState(() {
                                _contributionCurrency = currency;
                                _staleRateConfirmed = false;
                                _pendingIdempotencyKey = null;
                                _submitError = null;
                              });
                            },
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
                            ? const TextInputType.numberWithOptions(
                                decimal: true,
                              )
                            : TextInputType.number,
                        textInputAction: TextInputAction.next,
                        onEditingComplete: _noteFocusNode.requestFocus,
                        style: TextStyle(
                          fontFamily: NexusTypography.sansFamily,
                          fontSize: 26,
                          fontWeight: FontWeight.w500,
                          color: context.nexusColors.textPrimary,
                          fontFeatures: NexusTypography.tabularFeatures,
                        ),
                        decoration: _inputDecoration(
                          hintText: isDecimal ? '100.00' : '500 000',
                          suffixText: activeCode,
                          hasError: inlineError != null,
                          isDeposit: isDeposit,
                        ),
                      ),
                      const SizedBox(height: NexusSpacing.xs),

                      // Quiet currency note for withdrawal or same-currency deposit.
                      if (!isCrossCurrency)
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            isDeposit
                                ? 'Валюта цели: $goalCode · Можно пополнить в UZS, USD или EUR'
                                : 'Валюта цели: $goalCode · Можно забрать в UZS, USD или EUR',
                            style: context.nexusType.monoMeta.copyWith(
                              fontSize: 11,
                            ),
                            maxLines: 1,
                          ),
                        ),
                      const SizedBox(height: NexusSpacing.md),

                      // Quick amount chips or zero-balance withdrawal notice.
                      if (isWithdrawalBlocked)
                        Container(
                          padding: const EdgeInsets.all(NexusSpacing.md),
                          decoration: BoxDecoration(
                            color: context.nexusColors.background,
                            borderRadius: const BorderRadius.all(
                              Radius.circular(10),
                            ),
                            border: Border.all(
                              color: context.nexusColors.hairline,
                            ),
                          ),
                          child: Text(
                            'В копилке пока 0 — сначала пополните цель',
                            style: context.nexusType.bodySmall,
                          ),
                        )
                      else if (isDeposit || !isCrossCurrency)
                        _buildQuickChips(
                          goal: goal,
                          inputCurrency: activeCurrency,
                          remainingMinor: progress.remainingMinor.toInt(),
                          isDeposit: isDeposit,
                        ),

                      // Cross-currency conversion preview block.
                      if (isCrossCurrency) ...<Widget>[
                        const SizedBox(height: NexusSpacing.md),
                        _buildCrossCurrencyPreviewBlock(
                          goal: goal,
                          snapshot: crossSnapshot,
                          freshness: crossFreshness,
                          validated: crossLive,
                        ),
                      ],

                      // Live Rust preview or actionable inline error.
                      if (inlineError != null) ...<Widget>[
                        const SizedBox(height: NexusSpacing.md),
                        Text(
                          inlineError,
                          style: context.nexusType.bodySmall.copyWith(
                            color: context.nexusColors.error,
                          ),
                        ),
                      ] else if (crossLive != null && isDeposit) ...<Widget>[
                        const SizedBox(height: NexusSpacing.md),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            _formatLiveProgressLine(
                              crossLive.resultingProgress,
                              goal.currency,
                            ),
                            style: context.nexusType.monoAccent.copyWith(
                              color: !isDeposit
                                  ? context.nexusColors.textSecondary
                                  : crossLive.resultingProgress.isCompleted
                                  ? context.nexusColors.brightAccent
                                  : context.nexusColors.primary,
                            ),
                            maxLines: 1,
                          ),
                        ),
                      ] else if (sameLive != null) ...<Widget>[
                        const SizedBox(height: NexusSpacing.md),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            _formatLiveProgressLine(
                              sameLive.resultingProgress,
                              goal.currency,
                            ),
                            style: context.nexusType.monoAccent.copyWith(
                              color: !isDeposit
                                  ? context.nexusColors.textSecondary
                                  : sameLive.resultingProgress.isCompleted
                                  ? context.nexusColors.brightAccent
                                  : context.nexusColors.primary,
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
                          Flexible(
                            child: Text(
                              'Заметка',
                              style: context.nexusType.sectionLabel,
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
                                style: context.nexusType.monoMeta,
                              );
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: NexusSpacing.sm),
                      TextFormField(
                        controller: _noteController,
                        focusNode: _noteFocusNode,
                        enabled: !_isSubmitting && !isWithdrawalBlocked,
                        maxLength: 120,
                        buildCounter: (
                          context, {
                          required int currentLength,
                          required bool isFocused,
                          required int? maxLength,
                        }) => null,
                        textInputAction: TextInputAction.done,
                        textCapitalization: TextCapitalization.sentences,
                        style: context.nexusType.bodyMedium.copyWith(
                          color: context.nexusColors.textPrimary,
                        ),
                        onFieldSubmitted: (_) => _submit(goal),
                        decoration: _inputDecoration(
                          hintText: isDeposit
                              ? 'Например, зарплата или подарок'
                              : 'Например, покупка или расходы',
                          hasError: false,
                          isDeposit: isDeposit,
                        ),
                      ),
                      const SizedBox(height: NexusSpacing.xl),

                      // Confirmation CTA.
                      PressableScale(
                        enabled: !isSubmitDisabled,
                        child: SizedBox(
                          width: double.infinity,
                          height: 50,
                          child: FilledButton(
                            style: isDeposit
                                ? FilledButton.styleFrom(
                                    backgroundColor:
                                        context.nexusColors.ctaBackground,
                                    foregroundColor:
                                        context.nexusColors.ctaForeground,
                                    disabledBackgroundColor:
                                        context.nexusColors.surfaceHighlight,
                                    disabledForegroundColor:
                                        context.nexusColors.textMuted,
                                    minimumSize: const Size(
                                      double.infinity,
                                      50,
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
                                  )
                                : FilledButton.styleFrom(
                                    backgroundColor:
                                        context.nexusColors.surfaceHighlight,
                                    foregroundColor:
                                        context.nexusColors.textPrimary,
                                    disabledBackgroundColor:
                                        context.nexusColors.elevatedSurface,
                                    disabledForegroundColor:
                                        context.nexusColors.textMuted,
                                    minimumSize: const Size(
                                      double.infinity,
                                      50,
                                    ),
                                    side: BorderSide(
                                      color: context.nexusColors.hairline,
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
                            onPressed: isSubmitDisabled
                                ? null
                                : () => _submit(goal),
                            child: _isSubmitting
                                ? SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: context.nexusColors.textPrimary,
                                    ),
                                  )
                                : Text(
                                    isCrossCurrency
                                        ? (isDeposit
                                              ? 'Подтвердить и пополнить'
                                              : 'Подтвердить и забрать')
                                        : isDeposit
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
      },
    );
  }

  Widget _buildCrossCurrencyPreviewBlock({
    required SavingsGoal goal,
    required ExchangeRateSnapshot? snapshot,
    required RateFreshness freshness,
    required ValidatedCrossCurrencyTransactionDto? validated,
  }) {
    final isDeposit = _selectedKind == TransactionKindDto.deposit;
    final contribCode = MoneyFormatter.currencyCode(_contributionCurrency);
    final goalCode = MoneyFormatter.currencyCode(goal.currency);
    final isRefreshing = widget.exchangeRateController.isRefreshing;

    if (snapshot == null) {
      return Semantics(
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.all(NexusSpacing.md),
          decoration: BoxDecoration(
            color: context.nexusColors.elevatedSurface,
            borderRadius: const BorderRadius.all(Radius.circular(12)),
            border: Border.all(color: context.nexusColors.hairline),
          ),
          child: isRefreshing
              ? Row(
                  children: <Widget>[
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: context.nexusColors.textSecondary,
                      ),
                    ),
                    SizedBox(width: NexusSpacing.sm),
                    Text(
                      'Загрузка курса...',
                      style: context.nexusType.bodySmall,
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Курс $contribCode → $goalCode недоступен',
                      style: context.nexusType.numericSmall.copyWith(
                        color: context.nexusColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      widget.exchangeRateController.lastError ??
                          'Проверьте интернет и обновите курс',
                      style: context.nexusType.caption.copyWith(
                        fontSize: 12,
                        color: context.nexusColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: NexusSpacing.sm),
                    ExchangeRateActionButton(
                      label: 'Обновить курс',
                      onTap: () => widget.exchangeRateController.refreshRates(),
                      isEmphasized: true,
                    ),
                  ],
                ),
        ),
      );
    }

    final originalText = validated != null
        ? MoneyFormatter.formatAmount(
            validated.originalAmountMinor.toInt(),
            validated.originalCurrency,
          )
        : '—';
    final convertedText = validated != null
        ? MoneyFormatter.formatAmount(
            validated.convertedAmountMinor.toInt(),
            validated.goalCurrency,
          )
        : '—';
    final effectiveText = MoneyFormatter.formatDeadlineRu(snapshot.effectiveAt);
    final freshnessLabel = freshness == RateFreshness.fresh
        ? 'Актуально'
        : freshness == RateFreshness.cached
        ? 'Кэш'
        : 'Устарел';
    final freshnessColor = freshness == RateFreshness.stale
        ? context.nexusColors.warning
        : freshness == RateFreshness.fresh
        ? context.nexusColors.primary
        : context.nexusColors.textSecondary;

    return Container(
      padding: const EdgeInsets.all(NexusSpacing.md),
      decoration: BoxDecoration(
        color: context.nexusColors.elevatedSurface,
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        border: Border.all(color: context.nexusColors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _ConversionPreviewRow(
            label: isDeposit ? 'Вы вносите' : 'Вы забираете',
            value: originalText,
            valueColor: context.nexusColors.textPrimary,
          ),
          const SizedBox(height: 6),
          _ConversionPreviewRow(
            label: isDeposit ? 'Зачислится в цель' : 'Спишется с цели',
            value: convertedText,
            valueColor: validated == null
                ? context.nexusColors.textMuted
                : isDeposit
                ? context.nexusColors.primary
                : context.nexusColors.textPrimary,
          ),
          if (!isDeposit) ...<Widget>[
            const SizedBox(height: 6),
            _ConversionPreviewRow(
              label: 'Останется в копилке',
              value: validated != null
                  ? MoneyFormatter.formatAmount(
                      validated.resultingSavedMinor.toInt(),
                      validated.goalCurrency,
                    )
                  : '—',
              valueColor: validated != null
                  ? context.nexusColors.textSecondary
                  : context.nexusColors.textMuted,
            ),
          ],
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Divider(),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Text(
                          snapshot.rateDisplay,
                          style: context.nexusType.monoMeta.copyWith(
                            color: context.nexusColors.textPrimary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          freshnessLabel,
                          style: context.nexusType.monoMeta.copyWith(
                            fontSize: 11,
                            color: freshnessColor,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${snapshot.providerLabel} · $effectiveText',
                      style: context.nexusType.caption.copyWith(
                        fontSize: 11,
                        color: context.nexusColors.textMuted,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 48,
                height: 48,
                child: IconButton(
                  tooltip: 'Обновить курс',
                  onPressed: isRefreshing
                      ? null
                      : () => widget.exchangeRateController.refreshRates(),
                  icon: isRefreshing
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: context.nexusColors.textSecondary,
                          ),
                        )
                      : Icon(
                          Icons.refresh_rounded,
                          size: 17,
                          color: context.nexusColors.textSecondary,
                        ),
                ),
              ),
            ],
          ),
          if (freshness == RateFreshness.stale) ...<Widget>[
            const SizedBox(height: NexusSpacing.sm),
            InkWell(
              onTap: _isSubmitting
                  ? null
                  : () => setState(
                      () => _staleRateConfirmed = !_staleRateConfirmed,
                    ),
              borderRadius: const BorderRadius.all(Radius.circular(8)),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: Checkbox(
                        value: _staleRateConfirmed,
                        activeColor: context.nexusColors.primary,
                        checkColor: context.nexusColors.ctaForeground,
                        onChanged: _isSubmitting
                            ? null
                            : (v) => setState(
                                () => _staleRateConfirmed = v ?? false,
                              ),
                      ),
                    ),
                    const SizedBox(width: NexusSpacing.sm),
                    Expanded(
                      child: Text(
                        isDeposit
                            ? 'Подтверждаю зачисление по устаревшему курсу'
                            : 'Подтверждаю снятие по устаревшему курсу',
                        style: context.nexusType.caption.copyWith(
                          fontSize: 12,
                          color: context.nexusColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildQuickChips({
    required SavingsGoal goal,
    required CurrencyDto inputCurrency,
    required int remainingMinor,
    required bool isDeposit,
  }) {
    final chips = <(String, int)>[];

    if (isDeposit) {
      if (inputCurrency == CurrencyDto.uzs) {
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
      if (inputCurrency == goal.currency && remainingMinor > 0) {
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
          onTap: () => _setAmountMinor(amountMinor, inputCurrency),
          borderRadius: const BorderRadius.all(Radius.circular(8)),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: context.nexusColors.elevatedSurface,
              borderRadius: const BorderRadius.all(Radius.circular(8)),
              border: Border.all(color: context.nexusColors.hairline),
            ),
            child: Text(
              label,
              style: context.nexusType.monoMeta.copyWith(
                color: context.nexusColors.textSecondary,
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
        progress.overfundedMinor.toInt(),
        goal.currency,
      );
      return 'Накоплено $savedText · сверх цели +$extra';
    }
    if (progress.isCompleted) {
      return 'Накоплено $savedText · цель достигнута';
    }
    final remaining = MoneyFormatter.formatAmount(
      progress.remainingMinor.toInt(),
      goal.currency,
    );
    return 'Накоплено $savedText · осталось $remaining';
  }

  String _formatLiveProgressLine(
    GoalProgressDto progress,
    CurrencyDto currency,
  ) {
    if (progress.isOverfunded) {
      final extra = MoneyFormatter.formatAmount(
        progress.overfundedMinor.toInt(),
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
      progress.savedMinor.toInt(),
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
    final borderColor = hasError
        ? context.nexusColors.error
        : context.nexusColors.hairline;
    final focusedColor = hasError
        ? context.nexusColors.error
        : isDeposit
        ? context.nexusColors.primary
        : context.nexusColors.textPrimary.withValues(alpha: 0.32);

    return InputDecoration(
      hintText: hintText,
      hintStyle: context.nexusType.bodyMedium.copyWith(
        color: context.nexusColors.textMuted,
      ),
      suffixText: suffixText,
      suffixStyle: context.nexusType.currencyTag,
      filled: true,
      fillColor: context.nexusColors.background,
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

class _ConversionPreviewRow extends StatelessWidget {
  const _ConversionPreviewRow({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        Flexible(
          child: Text(
            label,
            style: context.nexusType.caption.copyWith(
              fontSize: 12,
              color: context.nexusColors.textSecondary,
            ),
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
              value,
              style: context.nexusType.numericSmall.copyWith(color: valueColor),
              maxLines: 1,
            ),
          ),
        ),
      ],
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
        color: context.nexusColors.background,
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        border: Border.all(color: context.nexusColors.hairline),
      ),
      child: Row(
        children: <Widget>[
          _buildSegment(
            context,
            label: 'Пополнить',
            kind: TransactionKindDto.deposit,
            duration: duration,
          ),
          _buildSegment(
            context,
            label: 'Забрать',
            kind: TransactionKindDto.withdrawal,
            duration: duration,
          ),
        ],
      ),
    );
  }

  Widget _buildSegment(
    BuildContext context, {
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
                  ? context.nexusColors.surfaceHighlight
                  : Colors.transparent,
              borderRadius: const BorderRadius.all(Radius.circular(8)),
              border: isSelected
                  ? Border.all(color: context.nexusColors.hairline)
                  : null,
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.nexusType.bodySmall.copyWith(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w500 : FontWeight.w400,
                color: isSelected
                    ? (kind == TransactionKindDto.deposit
                          ? context.nexusColors.primary
                          : context.nexusColors.textPrimary)
                    : context.nexusColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
