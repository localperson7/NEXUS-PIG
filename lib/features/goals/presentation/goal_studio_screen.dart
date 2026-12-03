import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart' show TextInputFormatter;
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/preferences/app_preferences.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/future_me/domain/future_me_letter.dart';
import 'package:nexus_pig/features/future_me/presentation/future_me_views.dart';
import 'package:nexus_pig/features/goals/domain/deadline_input.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_picker.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_store.dart';
import 'package:nexus_pig/features/goals/presentation/widgets/goal_artwork_slot.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

/// Result returned when popping [GoalStudioScreen].
class GoalStudioResult {
  const GoalStudioResult._({
    this.savedGoal,
    this.wasCreated = false,
    this.wasDeleted = false,
  });

  const GoalStudioResult.created(SavingsGoal goal)
    : this._(savedGoal: goal, wasCreated: true);

  const GoalStudioResult.updated(SavingsGoal goal)
    : this._(savedGoal: goal, wasCreated: false);

  const GoalStudioResult.deleted() : this._(wasDeleted: true);

  final SavingsGoal? savedGoal;
  final bool wasCreated;
  final bool wasDeleted;
}

/// Full-screen Create / Edit Goal Studio backed by Rust validation and local
/// SQLite + managed image persistence.
class GoalStudioScreen extends StatefulWidget {
  const GoalStudioScreen({
    super.key,
    required this.controller,
    required this.imagePicker,
    this.existingGoal,
  });

  final GoalsController controller;
  final GoalImagePicker imagePicker;
  final SavingsGoal? existingGoal;

  bool get isEditing => existingGoal != null;

  @override
  State<GoalStudioScreen> createState() => _GoalStudioScreenState();
}

class _GoalStudioScreenState extends State<GoalStudioScreen> {
  static const String _emptyNameError =
      'Введите название цели, например: На отпуск';
  static const String _invalidDateError =
      'Неверная дата. Исправьте её или выберите дату в календаре либо готовых вариантах.';

  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _amountController;
  late final TextEditingController _deadlineController;
  final GlobalKey<FormFieldState<String>> _deadlineFieldKey =
      GlobalKey<FormFieldState<String>>();
  final FocusNode _nameFocusNode = FocusNode();
  final FocusNode _amountFocusNode = FocusNode();

  late CurrencyDto _selectedCurrency;
  DateTime? _selectedDeadline;
  String? _pickedImagePath;
  bool _removeExistingImage = false;
  late bool _makeFeatured;

  FutureMeEdit? _letterEdit;
  bool _openingLetter = false;
  bool _isSubmitting = false;
  bool _hasAttemptedSubmit = false;
  String? _imageError;
  String? _submitError;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingGoal;
    _nameController = TextEditingController(text: existing?.name ?? '');
    _selectedCurrency = existing?.currency ?? CurrencyDto.uzs;
    _amountController = TextEditingController(
      text: existing == null
          ? ''
          : MoneyFormatter.formatTargetInputSeed(
              existing.targetMinor,
              existing.currency,
            ),
    );
    _selectedDeadline = existing?.deadline;
    _deadlineController = TextEditingController(
      text: existing?.deadline == null
          ? ''
          : DeadlineInput.format(existing!.deadline!),
    );
    _makeFeatured = existing?.isFeatured ?? false;

    _amountController.addListener(_onAmountChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = AppPreferences.of(context).visibleCurrencies;
    if (!widget.isEditing && !visible.contains(_selectedCurrency)) {
      _selectedCurrency = visible.first;
    }
  }

  @override
  void dispose() {
    _amountController.removeListener(_onAmountChanged);
    _nameController.dispose();
    _amountController.dispose();
    _deadlineController.dispose();
    _nameFocusNode.dispose();
    _amountFocusNode.dispose();
    super.dispose();
  }

  void _onAmountChanged() {
    if (!mounted) return;
    setState(() {
      if (_submitError != null) {
        _submitError = null;
      }
    });
  }

  static final ValueNotifier<bool> _idleImageProcessing = ValueNotifier<bool>(
    false,
  );

  /// Reports Web image decoding/resizing after the user picked a file.
  ValueListenable<bool> get _imageProcessing {
    final picker = widget.imagePicker;
    return picker is ProcessingGoalImagePicker
        ? picker.isProcessing
        : _idleImageProcessing;
  }

  bool get _hasActiveImage {
    if (_pickedImagePath != null && _pickedImagePath!.trim().isNotEmpty) {
      return true;
    }
    if (!_removeExistingImage &&
        widget.existingGoal?.imagePath != null &&
        widget.existingGoal!.imagePath!.trim().isNotEmpty) {
      return true;
    }
    return false;
  }

  bool get _isCurrencyLocked {
    final existing = widget.existingGoal;
    if (existing == null) return false;
    return existing.savedMinor > 0 ||
        widget.controller.hasTransactionsForGoal(existing.id);
  }

  bool get _shouldShowFeaturedToggle {
    final existing = widget.existingGoal;
    if (existing == null) {
      return widget.controller.hasActiveGoals;
    }
    if (existing.isCompleted) {
      return false;
    }
    return !existing.isFeatured;
  }

  String? _validateName(String? value) {
    if ((value ?? '').trim().isEmpty) return _emptyNameError;
    try {
      widget.controller.engine.validateGoalName(value ?? '');
      return null;
    } on GoalValidationException catch (error) {
      return error.message;
    }
  }

  /// Empty means no deadline. Anything else must be a complete, real
  /// `ДД.ММ.ГГГГ` date inside the allowed range.
  String? _validateDeadlineText(String? value) {
    final raw = (value ?? '').trim();
    if (raw.isEmpty) return null;
    final parsed = DeadlineInput.tryParse(raw);
    if (parsed == null) return _invalidDateError;
    // Editing may keep an unchanged past deadline, as GoalsController allows.
    if (parsed == widget.existingGoal?.deadline) return null;
    final today = widget.controller.currentCalendarDate;
    if (parsed.isBefore(today)) {
      return 'Дата уже прошла. Выберите сегодняшнюю или будущую дату.';
    }
    final maxDate = DateTime.utc(
      today.year + GoalsController.maxDeadlineHorizonYears,
      today.month,
      today.day,
    );
    if (parsed.isAfter(maxDate)) {
      return 'Дата не может быть позже чем через '
          '${GoalsController.maxDeadlineHorizonYears} лет.';
    }
    return null;
  }

  void _onDeadlineTextChanged(String value) {
    final raw = value.trim();
    setState(() {
      _selectedDeadline = raw.isEmpty ? null : DeadlineInput.tryParse(raw);
      _submitError = null;
    });
    // Once an error is visible, recheck on every edit so it clears as soon as
    // the date becomes valid.
    if (_deadlineFieldKey.currentState?.hasError ?? false) {
      _deadlineFieldKey.currentState!.validate();
    }
  }

  void _setDeadline(DateTime? date) {
    final text = date == null ? '' : DeadlineInput.format(date);
    _deadlineController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() {
      _selectedDeadline = date;
      _submitError = null;
    });
    _deadlineFieldKey.currentState?.didChange(text);
    if (_deadlineFieldKey.currentState?.hasError ?? false) {
      _deadlineFieldKey.currentState!.validate();
    }
  }

  String? _validateAmount(String? value) {
    try {
      widget.controller.engine.parseTargetAmount(
        value ?? '',
        _selectedCurrency,
      );
      return null;
    } on GoalValidationException catch (error) {
      return error.message;
    }
  }

  int? _tryParseAmountLive() {
    final raw = _amountController.text.trim();
    if (raw.isEmpty) return null;
    try {
      return widget.controller.engine.parseTargetAmount(raw, _selectedCurrency);
    } on GoalValidationException {
      return null;
    }
  }

  Future<void> _pickImage() async {
    if (_isSubmitting || _imageProcessing.value) return;
    setState(() => _imageError = null);
    try {
      final path = await widget.imagePicker.pickImagePath();
      if (!mounted || path == null || path.trim().isEmpty) {
        return;
      }
      setState(() {
        _pickedImagePath = path;
        _removeExistingImage = false;
        _imageError = null;
      });
    } on GoalImageImportException catch (error) {
      if (!mounted) return;
      setState(() => _imageError = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(
        () =>
            _imageError = 'Не удалось открыть выбор изображения на устройстве.',
      );
    }
  }

  void _clearImage() {
    if (_isSubmitting || _imageProcessing.value) return;
    setState(() {
      _pickedImagePath = null;
      _removeExistingImage = true;
      _imageError = null;
    });
  }

  Future<void> _pickDeadline() async {
    if (_isSubmitting) return;
    final day = widget.controller.currentCalendarDate;
    final today = DateTime(day.year, day.month, day.day);
    final lastDate = DateTime(
      today.year + GoalsController.maxDeadlineHorizonYears,
      today.month,
      today.day,
    );
    final initial =
        _selectedDeadline != null &&
            !_selectedDeadline!.isBefore(today) &&
            !_selectedDeadline!.isAfter(lastDate)
        ? DateTime(
            _selectedDeadline!.year,
            _selectedDeadline!.month,
            _selectedDeadline!.day,
          )
        : today;

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      currentDate: today,
      firstDate: today,
      lastDate: lastDate,
      helpText: 'Выберите целевую дату',
      cancelText: 'Отмена',
      confirmText: 'Выбрать',
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: Theme.of(context).colorScheme.copyWith(
              primary: context.nexusColors.primary,
              onPrimary: context.nexusColors.ctaForeground,
              surface: context.nexusColors.elevatedSurface,
              onSurface: context.nexusColors.textPrimary,
            ),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
    );

    if (!mounted || picked == null) return;
    _setDeadline(SavingsGoal.normalizeDateOnly(picked));
  }

  void _applyQuickDeadline({int months = 0, int years = 0}) {
    if (_isSubmitting) return;
    final now = widget.controller.currentCalendarDate;
    final target = DateTime(now.year + years, now.month + months, now.day);
    _setDeadline(SavingsGoal.normalizeDateOnly(target));
  }

  Future<void> _openLetterEditor() async {
    if (_openingLetter || _isSubmitting) return;
    final goal = widget.existingGoal;
    if (goal?.canOpenFutureMe == true) {
      await openFutureMeLetter(context, widget.controller, goal!);
      return;
    }
    setState(() => _openingLetter = true);
    try {
      var initialText = _letterEdit?.body ?? '';
      if (_letterEdit == null && goal?.futureMe != null) {
        final saved = await widget.controller.readFutureMeForEditing(goal!.id);
        if (!mounted) return;
        if (saved == null) {
          setState(
            () => _submitError = 'Письмо изменилось. Откройте цель заново.',
          );
          return;
        }
        initialText = saved.body;
      }
      if (!mounted) return;
      final result = await showFutureMeEditor(
        context,
        initialText: initialText,
        goalCompleted: goal != null && goal.savedMinor >= goal.targetMinor,
      );
      if (mounted && result != null) setState(() => _letterEdit = result);
    } catch (_) {
      if (mounted) {
        setState(() => _submitError = 'Не удалось открыть редактор письма');
      }
    } finally {
      if (mounted) setState(() => _openingLetter = false);
    }
  }

  Widget _buildFutureMe() {
    final goal = widget.existingGoal;
    final hasLetter = _letterEdit != null
        ? _letterEdit!.body != null
        : goal?.futureMe != null;
    final canOpen = goal?.canOpenFutureMe == true;
    final description = switch ((canOpen, hasLetter, _letterEdit != null)) {
      (true, _, _) => 'Письмо можно открыть',
      (false, true, true) => 'Письмо готово к сохранению',
      (false, true, false) => 'Письмо сохранено',
      (false, false, true) when goal?.futureMe != null =>
        'Письмо будет удалено при сохранении',
      _ when goal != null && goal.savedMinor >= goal.targetMinor =>
        'Цель уже достигнута. Новое письмо можно будет открыть сразу.',
      _ =>
        'Оставьте сообщение, которое откроется, когда цель будет достигнута.',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Письмо себе в будущее', style: context.nexusType.titleMedium),
        const SizedBox(height: 4),
        Text(description, style: context.nexusType.bodySmall),
        TextButton.icon(
          key: const ValueKey('goal-future-me'),
          onPressed: _openingLetter || _isSubmitting ? null : _openLetterEditor,
          icon: Icon(
            canOpen
                ? Icons.mark_email_read_outlined
                : Icons.mail_outline_rounded,
            size: 18,
          ),
          label: Text(
            canOpen
                ? 'Моё письмо'
                : hasLetter
                ? 'Изменить письмо'
                : 'Написать письмо',
          ),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    if (_isSubmitting || _openingLetter || _imageProcessing.value) return;
    FocusScope.of(context).unfocus();

    setState(() {
      _hasAttemptedSubmit = true;
      _submitError = null;
      _imageError = null;
    });

    final isValid = _formKey.currentState?.validate() ?? false;
    if (!isValid) {
      return;
    }
    // The visible text is authoritative: a typed date is the date saved.
    final deadlineText = _deadlineController.text.trim();
    final deadline = deadlineText.isEmpty
        ? null
        : DeadlineInput.tryParse(deadlineText);

    setState(() => _isSubmitting = true);

    try {
      final existing = widget.existingGoal;
      if (existing == null) {
        final created = await widget.controller.createGoal(
          rawName: _nameController.text,
          rawTargetAmount: _amountController.text,
          currency: _selectedCurrency,
          deadline: deadline,
          sourceImagePath: _pickedImagePath,
          makeFeatured: _makeFeatured,
          futureMe: _letterEdit,
        );
        if (!mounted) return;
        Navigator.of(context).pop(GoalStudioResult.created(created));
      } else {
        final updated = await widget.controller.updateGoal(
          existing: existing,
          rawName: _nameController.text,
          rawTargetAmount: _amountController.text,
          currency: _selectedCurrency,
          deadline: deadline,
          newSourceImagePath: _pickedImagePath,
          removeImage: _removeExistingImage && _pickedImagePath == null,
          isFeatured: existing.isCompleted
              ? false
              : (_makeFeatured || existing.isFeatured),
          futureMe: _letterEdit,
        );
        if (!mounted) return;
        Navigator.of(context).pop(GoalStudioResult.updated(updated));
      }
    } on GoalImageImportException catch (error) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _imageError = error.message;
      });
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
        _submitError = 'Не удалось сохранить цель. Попробуйте ещё раз.';
      });
    }
  }

  Future<void> _confirmDelete() async {
    final existing = widget.existingGoal;
    if (existing == null || _isSubmitting) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: context.nexusColors.elevatedSurface,
          shape: RoundedRectangleBorder(
            borderRadius: NexusRadii.borderMd,
            side: BorderSide(color: context.nexusColors.hairline),
          ),
          title: Text('Удалить цель?', style: context.nexusType.headlineMedium),
          content: Text(
            'Цель «${existing.name}» и её локальная копия фото будут удалены с устройства.',
            style: context.nexusType.bodyMedium,
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(
                'Отмена',
                style: TextStyle(color: context.nexusColors.textSecondary),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(
                'Удалить',
                style: TextStyle(
                  color: context.nexusColors.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;
    setState(() => _isSubmitting = true);
    try {
      await widget.controller.deleteGoal(existing.id);
      if (!mounted) return;
      Navigator.of(context).pop(const GoalStudioResult.deleted());
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _submitError = 'Не удалось удалить цель. Попробуйте ещё раз.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final visibleCurrencies = AppPreferences.of(context).visibleCurrencies;
    final originalCurrency = widget.existingGoal?.currency;
    final hiddenAccountingCurrency =
        originalCurrency != null &&
        !visibleCurrencies.contains(originalCurrency);

    final screenWidth = MediaQuery.sizeOf(context).width;
    final horizontalPadding = screenWidth >= 390
        ? NexusSpacing.xl
        : NexusSpacing.lg;
    final currencyCode = MoneyFormatter.currencyCode(_selectedCurrency);
    final liveParsedMinor = _tryParseAmountLive();
    final isDecimalCurrency = _selectedCurrency != CurrencyDto.uzs;

    return Scaffold(
      backgroundColor: context.nexusColors.background,
      resizeToAvoidBottomInset: true,
      body: Column(
        children: <Widget>[
          // Compact top navigation bar.
          SafeArea(
            bottom: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPadding - 12,
                    NexusSpacing.sm,
                    horizontalPadding - 12,
                    NexusSpacing.sm,
                  ),
                  child: Row(
                    children: <Widget>[
                      SizedBox(
                        width: 48,
                        height: 48,
                        child: IconButton(
                          tooltip: 'Назад',
                          onPressed: _isSubmitting
                              ? null
                              : () => Navigator.of(context).pop(),
                          icon: Icon(
                            Icons.arrow_back_rounded,
                            size: 22,
                            color: context.nexusColors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: NexusSpacing.xs),
                      Expanded(
                        child: Text(
                          widget.isEditing
                              ? 'Редактировать цель'
                              : 'Новая цель',
                          style: context.nexusType.headlineMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (widget.isEditing)
                        SizedBox(
                          width: 48,
                          height: 48,
                          child: IconButton(
                            tooltip: 'Удалить цель',
                            onPressed: _isSubmitting ? null : _confirmDelete,
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 21,
                              color: context.nexusColors.error,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const Divider(),

          // Scrollable form body.
          Expanded(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                horizontalPadding,
                NexusSpacing.xl,
                horizontalPadding,
                NexusSpacing.xxl,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Form(
                    key: _formKey,
                    autovalidateMode: _hasAttemptedSubmit
                        ? AutovalidateMode.onUserInteraction
                        : AutovalidateMode.disabled,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        // 1. Optional photo section.
                        _buildImageSection(),
                        if (_imageError != null) ...<Widget>[
                          const SizedBox(height: NexusSpacing.sm),
                          Text(
                            _imageError!,
                            style: context.nexusType.bodySmall.copyWith(
                              color: context.nexusColors.error,
                            ),
                          ),
                        ],
                        const SizedBox(height: NexusSpacing.xxl),

                        // 2. Goal Name field.
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                'Название цели',
                                style: context.nexusType.sectionLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: NexusSpacing.sm),
                            ValueListenableBuilder<TextEditingValue>(
                              valueListenable: _nameController,
                              builder: (context, value, _) {
                                return Text(
                                  '${value.text.runes.length}/60',
                                  style: context.nexusType.monoMeta,
                                );
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: NexusSpacing.sm),
                        TextFormField(
                          controller: _nameController,
                          focusNode: _nameFocusNode,
                          enabled: !_isSubmitting,
                          maxLength: 60,
                          buildCounter: (
                            context, {
                            required int currentLength,
                            required bool isFocused,
                            required int? maxLength,
                          }) => null,
                          textInputAction: TextInputAction.next,
                          textCapitalization: TextCapitalization.sentences,
                          style: context.nexusType.titleMedium,
                          validator: _validateName,
                          onFieldSubmitted: (_) =>
                              _amountFocusNode.requestFocus(),
                          decoration: _inputDecoration(
                            hintText: 'Введите название цели',
                          ),
                        ),
                        const SizedBox(height: NexusSpacing.xxl),

                        // 3. Currency selector.
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                'Валюта',
                                style: context.nexusType.sectionLabel,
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
                                  'Конвертация · Этап 04',
                                  style: context.nexusType.monoMeta,
                                  maxLines: 1,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: NexusSpacing.sm),
                        _CurrencySegmentedControl(
                          currencies: CurrencyDto.values
                              .where(
                                (currency) =>
                                    visibleCurrencies.contains(currency) ||
                                    currency == originalCurrency,
                              )
                              .toList(),
                          selected: _selectedCurrency,
                          enabled: !_isSubmitting && !_isCurrencyLocked,
                          onChanged: (currency) {
                            setState(() {
                              _selectedCurrency = currency;
                              _submitError = null;
                            });
                            if (_hasAttemptedSubmit) {
                              _formKey.currentState?.validate();
                            }
                          },
                        ),
                        if (hiddenAccountingCurrency) ...<Widget>[
                          const SizedBox(height: NexusSpacing.xs),
                          Text(
                            '${MoneyFormatter.currencyCode(originalCurrency)} — валюта этой цели, скрыта в настройках',
                            style: context.nexusType.bodySmall,
                          ),
                        ],
                        if (_isCurrencyLocked) ...<Widget>[
                          const SizedBox(height: NexusSpacing.xs),
                          Text(
                            'Валюту цели с операциями нельзя изменить · Этап 04',
                            style: context.nexusType.monoMeta.copyWith(
                              fontSize: 11,
                            ),
                          ),
                        ],
                        const SizedBox(height: NexusSpacing.xxl),

                        // 4. Target Amount field.
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                'Целевая сумма',
                                style: context.nexusType.sectionLabel,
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
                                  isDecimalCurrency
                                      ? 'До 2 знаков'
                                      : 'Целое число',
                                  style: context.nexusType.monoMeta,
                                  maxLines: 1,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: NexusSpacing.sm),
                        TextFormField(
                          controller: _amountController,
                          focusNode: _amountFocusNode,
                          enabled: !_isSubmitting,
                          keyboardType: isDecimalCurrency
                              ? const TextInputType.numberWithOptions(
                                  decimal: true,
                                )
                              : TextInputType.number,
                          textInputAction: TextInputAction.done,
                          style: TextStyle(
                            fontFamily: NexusTypography.sansFamily,
                            fontSize: 22,
                            fontWeight: FontWeight.w500,
                            color: context.nexusColors.textPrimary,
                            fontFeatures: NexusTypography.tabularFeatures,
                          ),
                          validator: _validateAmount,
                          decoration: _inputDecoration(
                            hintText: isDecimalCurrency
                                ? '1 250.00'
                                : '17 000 000',
                            suffixText: currencyCode,
                          ),
                        ),
                        if (liveParsedMinor != null) ...<Widget>[
                          const SizedBox(height: NexusSpacing.sm),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              widget.isEditing
                                  ? 'Новая цель: ${MoneyFormatter.formatAmount(liveParsedMinor, _selectedCurrency)}'
                                  : 'Цель ${MoneyFormatter.formatAmount(liveParsedMinor, _selectedCurrency)} · старт с 0',
                              style: context.nexusType.monoMeta.copyWith(
                                color: context.nexusColors.textSecondary,
                              ),
                              maxLines: 1,
                            ),
                          ),
                        ],
                        const SizedBox(height: NexusSpacing.xxl),

                        // 5. Optional Target Date.
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                'Целевая дата',
                                style: context.nexusType.sectionLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            SizedBox(width: NexusSpacing.sm),
                            Flexible(
                              child: Text(
                                'Необязательно',
                                style: context.nexusType.monoMeta,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: NexusSpacing.sm),
                        _buildDeadlineControl(),
                        const SizedBox(height: NexusSpacing.sm),
                        Wrap(
                          spacing: NexusSpacing.sm,
                          runSpacing: NexusSpacing.sm,
                          children: <Widget>[
                            _QuickChip(
                              label: '+3 мес',
                              onTap: () => _applyQuickDeadline(months: 3),
                            ),
                            _QuickChip(
                              label: '+6 мес',
                              onTap: () => _applyQuickDeadline(months: 6),
                            ),
                            _QuickChip(
                              label: '+1 год',
                              onTap: () => _applyQuickDeadline(years: 1),
                            ),
                          ],
                        ),

                        if (widget.controller.supportsFutureMe) ...[
                          const SizedBox(height: NexusSpacing.xxl),
                          _buildFutureMe(),
                        ],

                        // 6. Optional Featured toggle.
                        if (_shouldShowFeaturedToggle) ...<Widget>[
                          const SizedBox(height: NexusSpacing.xxl),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: NexusSpacing.lg,
                              vertical: NexusSpacing.sm,
                            ),
                            decoration: BoxDecoration(
                              color: context.nexusColors.surface,
                              borderRadius: const BorderRadius.all(
                                Radius.circular(12),
                              ),
                              border: Border.all(
                                color: context.nexusColors.hairline,
                              ),
                            ),
                            child: Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    'Показать на Главной',
                                    style: context.nexusType.titleMedium,
                                  ),
                                ),
                                Switch(
                                  value: _makeFeatured,
                                  activeThumbColor:
                                      context.nexusColors.ctaForeground,
                                  activeTrackColor: context.nexusColors.primary,
                                  onChanged: _isSubmitting
                                      ? null
                                      : (value) => setState(
                                          () => _makeFeatured = value,
                                        ),
                                ),
                              ],
                            ),
                          ),
                        ],

                        if (_submitError != null) ...<Widget>[
                          const SizedBox(height: NexusSpacing.lg),
                          Container(
                            padding: const EdgeInsets.all(NexusSpacing.md),
                            decoration: BoxDecoration(
                              color: context.nexusColors.error.withValues(
                                alpha: 0.12,
                              ),
                              borderRadius: const BorderRadius.all(
                                Radius.circular(12),
                              ),
                              border: Border.all(
                                color: context.nexusColors.error.withValues(
                                  alpha: 0.4,
                                ),
                              ),
                            ),
                            child: Text(
                              _submitError!,
                              style: context.nexusType.bodySmall.copyWith(
                                color: context.nexusColors.error,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Sticky bottom confirmation bar.
          Container(
            decoration: BoxDecoration(
              color: context.nexusColors.background,
              border: Border(
                top: BorderSide(color: context.nexusColors.hairline),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      horizontalPadding,
                      NexusSpacing.md,
                      horizontalPadding,
                      NexusSpacing.md,
                    ),
                    child: PressableScale(
                      enabled: !_isSubmitting,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: double.infinity,
                          minHeight: 50,
                        ),
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: context.nexusColors.ctaBackground,
                            foregroundColor: context.nexusColors.ctaForeground,
                            disabledBackgroundColor:
                                context.nexusColors.surfaceHighlight,
                            disabledForegroundColor:
                                context.nexusColors.textMuted,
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
                          ),
                          onPressed: _isSubmitting ? null : _submit,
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
                                  widget.isEditing
                                      ? 'Сохранить изменения'
                                      : 'Создать цель',
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildImageSection() {
    return Container(
      padding: const EdgeInsets.all(NexusSpacing.md),
      decoration: BoxDecoration(
        color: context.nexusColors.surface,
        borderRadius: const BorderRadius.all(Radius.circular(14)),
        border: Border.all(color: context.nexusColors.hairline),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          GoalArtworkSlot(
            width: 72,
            height: 84,
            borderRadius: 8,
            previewSourcePath: _pickedImagePath,
            managedImageRef: _removeExistingImage
                ? null
                : widget.existingGoal?.imagePath,
            imageStore: widget.controller.imageStore,
          ),
          const SizedBox(width: NexusSpacing.md),
          Expanded(
            child: ValueListenableBuilder<bool>(
              valueListenable: _imageProcessing,
              builder: (context, processing, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    _hasActiveImage ? 'Фото выбрано' : 'Фото покупки',
                    style: context.nexusType.titleMedium,
                  ),
                  const SizedBox(height: 2),
                  Semantics(
                    liveRegion: processing,
                    child: Text(
                      processing
                          ? 'Обработка фото…'
                          : 'Локальная копия в приложении',
                      key: const ValueKey<String>('goal-image-caption'),
                      style: context.nexusType.caption,
                    ),
                  ),
                  const SizedBox(height: NexusSpacing.sm),
                  Wrap(
                    spacing: NexusSpacing.sm,
                    runSpacing: NexusSpacing.xs,
                    children: <Widget>[
                      _SurfaceActionButton(
                        label: _hasActiveImage ? 'Заменить' : 'Выбрать фото',
                        onTap: _pickImage,
                      ),
                      if (_hasActiveImage)
                        _SurfaceActionButton(
                          label: 'Удалить',
                          isDestructive: true,
                          onTap: _clearImage,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDeadlineControl() {
    final hasText = _deadlineController.text.isNotEmpty;
    final base = _inputDecoration(hintText: 'ДД.ММ.ГГГГ');
    return TextFormField(
      key: _deadlineFieldKey,
      controller: _deadlineController,
      enabled: !_isSubmitting,
      keyboardType: TextInputType.datetime,
      textInputAction: TextInputAction.done,
      inputFormatters: const <TextInputFormatter>[DeadlineInputFormatter()],
      autovalidateMode: AutovalidateMode.onUnfocus,
      validator: _validateDeadlineText,
      onChanged: _onDeadlineTextChanged,
      style: context.nexusType.titleMedium.copyWith(
        fontFeatures: NexusTypography.tabularFeatures,
      ),
      decoration: base.copyWith(
        helperText: 'Формат: ДД.ММ.ГГГГ',
        errorMaxLines: 3,
        helperStyle: context.nexusType.caption.copyWith(
          color: context.nexusColors.textMuted,
        ),
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (hasText)
              IconButton(
                key: const ValueKey<String>('goal-deadline-clear'),
                tooltip: 'Очистить дату',
                onPressed: _isSubmitting ? null : () => _setDeadline(null),
                icon: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: context.nexusColors.textMuted,
                ),
              ),
            IconButton(
              key: const ValueKey<String>('goal-deadline-calendar'),
              tooltip: 'Выбрать дату в календаре',
              onPressed: _isSubmitting ? null : _pickDeadline,
              icon: Icon(
                Icons.calendar_today_outlined,
                size: 17,
                color: context.nexusColors.textSecondary,
              ),
            ),
            const SizedBox(width: NexusSpacing.xs),
          ],
        ),
      ),
    );
  }

  InputDecoration _inputDecoration({
    required String hintText,
    String? suffixText,
  }) {
    return InputDecoration(
      hintText: hintText,
      hintStyle: context.nexusType.bodyMedium.copyWith(
        color: context.nexusColors.textMuted,
      ),
      suffixText: suffixText,
      suffixStyle: context.nexusType.currencyTag,
      counterStyle: context.nexusType.caption,
      errorMaxLines: 2,
      errorStyle: context.nexusType.bodySmall.copyWith(
        color: context.nexusColors.error,
        fontSize: 12,
      ),
      filled: true,
      fillColor: context.nexusColors.surface,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: NexusSpacing.lg,
        vertical: 14,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
        borderSide: BorderSide(color: context.nexusColors.hairline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
        borderSide: BorderSide(color: context.nexusColors.hairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
        borderSide: BorderSide(color: context.nexusColors.primary, width: 1.2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
        borderSide: BorderSide(color: context.nexusColors.error, width: 1.2),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
        borderSide: BorderSide(color: context.nexusColors.error, width: 1.2),
      ),
    );
  }
}

class _CurrencySegmentedControl extends StatelessWidget {
  const _CurrencySegmentedControl({
    required this.selected,
    required this.currencies,
    required this.enabled,
    required this.onChanged,
  });

  final CurrencyDto selected;
  final List<CurrencyDto> currencies;
  final bool enabled;
  final ValueChanged<CurrencyDto> onChanged;

  static const List<(CurrencyDto, String)> _options = <(CurrencyDto, String)>[
    (CurrencyDto.uzs, "UZS · so'm"),
    (CurrencyDto.usd, 'USD · \$'),
    (CurrencyDto.eur, 'EUR · €'),
    (CurrencyDto.rub, 'RUB · ₽'),
    (CurrencyDto.byn, 'BYN · Br'),
  ];

  @override
  Widget build(BuildContext context) {
    final duration = NexusMotion.resolve(
      context,
      const Duration(milliseconds: 180),
    );
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: context.nexusColors.surface,
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        border: Border.all(color: context.nexusColors.hairline),
      ),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
          final columns = (bounds.maxWidth ~/ (86 * scale)).clamp(
            1,
            currencies.length,
          );
          final width = bounds.maxWidth / columns;
          return Wrap(
            children: _options
                .where((entry) => currencies.contains(entry.$1))
                .map((entry) {
                  final currency = entry.$1;
                  final label = entry.$2;
                  final isSelected = currency == selected;
                  return SizedBox(
                    width: width,
                    child: Semantics(
                      button: true,
                      selected: isSelected,
                      label: label,
                      child: InkWell(
                        onTap: enabled ? () => onChanged(currency) : null,
                        borderRadius: const BorderRadius.all(
                          Radius.circular(8),
                        ),
                        child: AnimatedContainer(
                          duration: duration,
                          curve: NexusMotion.curve,
                          alignment: Alignment.center,
                          constraints: const BoxConstraints(minHeight: 48),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? context.nexusColors.surfaceHighlight
                                : Colors.transparent,
                            borderRadius: const BorderRadius.all(
                              Radius.circular(8),
                            ),
                            border: isSelected
                                ? Border.all(
                                    color: context.nexusColors.hairline,
                                  )
                                : null,
                          ),
                          child: Text(
                            label,
                            textAlign: TextAlign.center,
                            style: context.nexusType.monoMeta.copyWith(
                              color: isSelected
                                  ? context.nexusColors.primary
                                  : context.nexusColors.textSecondary,
                              fontWeight: isSelected
                                  ? FontWeight.w500
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                })
                .toList(),
          );
        },
      ),
    );
  }
}

class _QuickChip extends StatelessWidget {
  const _QuickChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: const BorderRadius.all(Radius.circular(8)),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: context.nexusColors.surface,
          borderRadius: const BorderRadius.all(Radius.circular(8)),
          border: Border.all(color: context.nexusColors.hairline),
        ),
        child: Text(
          label,
          style: context.nexusType.caption.copyWith(
            color: context.nexusColors.textSecondary,
            fontSize: 12,
          ),
        ),
      ),
    );
  }
}

class _SurfaceActionButton extends StatelessWidget {
  const _SurfaceActionButton({
    required this.label,
    required this.onTap,
    this.isDestructive = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool isDestructive;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: const BorderRadius.all(Radius.circular(8)),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: context.nexusColors.elevatedSurface,
          borderRadius: const BorderRadius.all(Radius.circular(8)),
          border: Border.all(color: context.nexusColors.hairline),
        ),
        child: Text(
          label,
          style: context.nexusType.bodySmall.copyWith(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: isDestructive
                ? context.nexusColors.error
                : context.nexusColors.textPrimary,
          ),
        ),
      ),
    );
  }
}
