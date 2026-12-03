import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/preferences/app_preferences.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/exchange/state/exchange_rate_controller.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/features/settings/domain/data_export_port.dart';
import 'package:nexus_pig/features/settings/presentation/theme_preference_tile.dart';
import 'package:nexus_pig/features/settings/state/settings_controller.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;
import 'package:path/path.dart' as p;

/// Interface, display currency, exchange rates, privacy and export, about.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.exchangeRates,
    required this.onDisplayCurrencyChanged,
    required this.appInfo,
    required this.exportService,
    required this.exportPicker,
  });

  final SettingsController settings;
  final ExchangeRateController exchangeRates;
  final ValueChanged<CurrencyDto?> onDisplayCurrencyChanged;
  final Future<AppInfo> appInfo;

  /// Null when the app runs without local export storage.
  final DataExportPort? exportService;
  final ExportLocationPicker exportPicker;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

enum _ExportState { idle, working, done, failed }

class _SettingsScreenState extends State<SettingsScreen> {
  _ExportState _exportState = _ExportState.idle;
  String? _exportMessage;

  Future<void> _export() async {
    final service = widget.exportService;
    if (service == null || _exportState == _ExportState.working) return;
    setState(() {
      _exportState = _ExportState.working;
      _exportMessage = null;
    });
    try {
      ExportSummary? summary;
      if (isAndroidOsHost) {
        summary = await service.exportToAndroidSaf();
        if (!mounted) return;
        if (summary == null) {
          setState(() => _exportState = _ExportState.idle);
          return;
        }
      } else {
        final path = await widget.exportPicker.pickSavePath(
          service.suggestedFileName(),
        );
        if (!mounted) return;
        if (path == null) {
          setState(() => _exportState = _ExportState.idle);
          return;
        }
        try {
          summary = await service.writeTo(path);
        } on ExportTargetExistsException {
          if (!mounted) return;
          final replace = await showDialog<bool>(
            context: context,
            animationStyle: MediaQuery.disableAnimationsOf(context)
                ? AnimationStyle.noAnimation
                : null,
            builder: (dialogContext) => AlertDialog(
              backgroundColor: context.nexusColors.elevatedSurface,
              title: Text(
                'Файл уже существует',
                style: context.nexusType.headlineMedium,
              ),
              content: Text(
                'Заменить «${p.basename(path)}» новым экспортом?',
                style: context.nexusType.bodyMedium,
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Отмена'),
                ),
                TextButton(
                  key: const ValueKey<String>('export-replace'),
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Заменить'),
                ),
              ],
            ),
          );
          if (!mounted) return;
          if (replace != true) {
            setState(() => _exportState = _ExportState.idle);
            return;
          }
          summary = await service.writeTo(path, overwrite: true);
        }
      }
      if (!mounted) return;
      setState(() {
        _exportState = _ExportState.done;
        _exportMessage = 'Файл сохранён\n${p.basename(summary!.path)}';
      });
    } on ExportWriteException {
      _fail('Не удалось сохранить файл. Выберите другое место');
    } on UnimplementedError {
      _fail('Сохранение файла не поддерживается на этом устройстве');
    } catch (_) {
      _fail('Не удалось подготовить экспорт. Попробуйте снова');
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _exportState = _ExportState.failed;
      _exportMessage = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final horizontal = width >= 390 ? NexusSpacing.xl : NexusSpacing.lg;
    final systemReduced = AppPreferences.of(context).systemReduceMotion;
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        widget.settings,
        widget.exchangeRates,
      ]),
      builder: (context, _) {
        final settings = widget.settings.settings;
        final rates = widget.exchangeRates;
        final displayCurrency = settings.displayCurrency;
        final hasDisplayRate = rates.cachedRates.any(
          (rate) => rate.targetCurrency == displayCurrency,
        );
        return SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 576),
              child: ListView(
                key: const PageStorageKey<String>('settings-list'),
                padding: EdgeInsets.fromLTRB(
                  horizontal,
                  NexusSpacing.md,
                  horizontal,
                  NexusSpacing.xxxl,
                ),
                children: <Widget>[
                  Text('Настройки', style: context.nexusType.headlineMedium),

                  if (widget.settings.error != null) ...[
                    const SizedBox(height: NexusSpacing.md),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        widget.settings.error!,
                        style: context.nexusType.bodyMedium,
                      ),
                    ),
                  ],
                  const _SectionLabel('Оформление'),
                  _Group(
                    children: <Widget>[
                      ThemePreferenceTile(settings: widget.settings),
                      _SwitchRow(
                        key: const ValueKey<String>('settings-animations'),
                        title: 'Декоративные анимации',
                        subtitle: 'Заливка копилки, карточки и суммы',
                        value: settings.decorativeAnimations,
                        onChanged: widget.settings.setDecorativeAnimations,
                      ),
                      _SwitchRow(
                        key: const ValueKey<String>('settings-reduce-motion'),
                        title: 'Уменьшить движение',
                        subtitle: systemReduced
                            ? 'Включено системой'
                            : 'Ограничивает движение и переходы',
                        value: settings.reduceMotion || systemReduced,
                        onChanged: systemReduced
                            ? null
                            : widget.settings.setReduceMotion,
                      ),
                      _SwitchRow(
                        key: const ValueKey<String>('settings-haptics'),
                        title: 'Тактильный отклик',
                        subtitle: NexusHaptics.isSupported
                            ? 'При записи операции'
                            : 'Доступен на Android и iOS',
                        value: NexusHaptics.isSupported && settings.haptics,
                        onChanged: NexusHaptics.isSupported
                            ? widget.settings.setHaptics
                            : null,
                      ),
                    ],
                  ),
                  const _SectionLabel('Валюта отображения'),
                  _CurrencyChoice(
                    selected: displayCurrency,
                    currencies: settings.visibleCurrencies,
                    onSelected: widget.onDisplayCurrencyChanged,
                  ),
                  const SizedBox(height: NexusSpacing.sm),
                  Text(
                    displayCurrency != null && !hasDisplayRate
                        ? 'Курс для ${MoneyFormatter.currencyCode(displayCurrency)} недоступен. '
                              'Главная показывает суммы в валюте цели'
                        : 'Для сумм на главной. Если курс недоступен, '
                              'используется валюта цели',
                    style: context.nexusType.bodySmall,
                  ),
                  const _SectionLabel('Отображаемые валюты'),
                  _CurrencyVisibility(
                    visible: settings.visibleCurrencies,
                    onChanged: widget.settings.setCurrencyVisible,
                  ),
                  const _SectionLabel('Курсы валют'),
                  _RatesSection(rates: rates),
                  const _SectionLabel('Данные и приватность'),
                  const _PrivacyNotes(),
                  const SizedBox(height: NexusSpacing.lg),
                  _ExportBlock(
                    available: widget.exportService != null,
                    state: _exportState,
                    message: _exportMessage,
                    onExport: _export,
                  ),
                  const _SectionLabel('О приложении'),
                  FutureBuilder<AppInfo>(
                    future: widget.appInfo,
                    builder: (context, snapshot) =>
                        _AboutSection(info: snapshot.data),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(
      top: NexusSpacing.xxl,
      bottom: NexusSpacing.sm,
    ),
    child: Semantics(
      header: true,
      child: Text(text, style: context.nexusType.sectionLabel),
    ),
  );
}

/// Rows on one surface separated by hairlines.
class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    color: context.nexusColors.surface,
    shape: RoundedRectangleBorder(
      borderRadius: NexusRadii.borderMd,
      side: BorderSide(color: context.nexusColors.hairline),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: <Widget>[
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0)
            Divider(
              height: 1,
              indent: NexusSpacing.lg,
              color: context.nexusColors.hairline,
            ),
          children[i],
        ],
      ],
    ),
  );
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => SwitchListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    title: Text(
      title,
      style: context.nexusType.bodyMedium.copyWith(
        color: onChanged == null
            ? context.nexusColors.textSecondary
            : context.nexusColors.textPrimary,
      ),
    ),
    subtitle: Text(subtitle, style: context.nexusType.bodySmall),
    value: value,
    onChanged: onChanged,
    activeThumbColor: context.nexusColors.ctaForeground,
    activeTrackColor: context.nexusColors.primary,
    inactiveThumbColor: context.nexusColors.textSecondary,
    inactiveTrackColor: context.nexusColors.surfaceHighlight,
  );
}

class _CurrencyChoice extends StatelessWidget {
  const _CurrencyChoice({
    required this.selected,
    required this.currencies,
    required this.onSelected,
  });

  final CurrencyDto? selected;
  final List<CurrencyDto> currencies;
  final ValueChanged<CurrencyDto?> onSelected;

  @override
  Widget build(BuildContext context) => Material(
    color: context.nexusColors.surface,
    shape: RoundedRectangleBorder(
      borderRadius: NexusRadii.borderMd,
      side: BorderSide(color: context.nexusColors.hairline),
    ),
    child: Padding(
      padding: const EdgeInsets.all(4),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final largeText = MediaQuery.textScalerOf(context).scale(13) > 16;
          final useEqualColumns =
              currencies.length > 3 || bounds.maxWidth < 300 || largeText;
          final columns = largeText || currencies.length < 4 ? 2 : 3;
          return Wrap(
            children: [
              for (final currency in [null, ...currencies])
                SizedBox(
                  width: useEqualColumns
                      ? bounds.maxWidth / columns
                      : bounds.maxWidth * (currency == null ? 0.4 : 0.2),
                  child: Semantics(
                    selected: currency == selected,
                    inMutuallyExclusiveGroup: true,
                    button: true,
                    child: Ink(
                      decoration: BoxDecoration(
                        color: currency == selected
                            ? context.nexusColors.surfaceHighlight
                            : null,
                        borderRadius: NexusRadii.borderSm,
                      ),
                      child: InkWell(
                        key: ValueKey(
                          'settings-currency-${currency?.name ?? 'goal'}',
                        ),
                        onTap: () => onSelected(currency),
                        borderRadius: NexusRadii.borderSm,
                        child: Container(
                          alignment: Alignment.center,
                          constraints: const BoxConstraints(minHeight: 48),
                          child: Text(
                            currency == null
                                ? 'Валюта цели'
                                : MoneyFormatter.currencyCode(currency),
                            textAlign: TextAlign.center,
                            style: context.nexusType.bodySmall.copyWith(
                              color: currency == selected
                                  ? context.nexusColors.textPrimary
                                  : context.nexusColors.textSecondary,
                              fontWeight: currency == selected
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}

class _CurrencyVisibility extends StatelessWidget {
  const _CurrencyVisibility({required this.visible, required this.onChanged});

  final List<CurrencyDto> visible;
  final void Function(CurrencyDto, bool) onChanged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
      final spacing = NexusSpacing.xs.toDouble();
      final columns = ((bounds.maxWidth + spacing) ~/ (92 * scale + spacing))
          .clamp(1, CurrencyDto.values.length);
      final width = (bounds.maxWidth - spacing * (columns - 1)) / columns;
      return Wrap(
        spacing: spacing,
        children: [
          for (final currency in CurrencyDto.values)
            SizedBox(
              width: width,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: CheckboxListTile(
                  key: ValueKey('currency-visible-${currency.name}'),
                  value: visible.contains(currency),
                  onChanged: visible.length == 1 && visible.contains(currency)
                      ? null
                      : (value) => onChanged(currency, value!),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  dense: true,
                  title: Text(
                    MoneyFormatter.currencyCode(currency),
                    style: context.nexusType.bodySmall,
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _RatesSection extends StatelessWidget {
  const _RatesSection({required this.rates});

  final ExchangeRateController rates;

  @override
  Widget build(BuildContext context) {
    final retrieved = rates.latestRetrievedAt;
    final effective = rates.latestEffectiveAt;
    final freshness = rates.freshnessFor(CurrencyDto.usd, CurrencyDto.uzs);
    final failed = rates.lastError != null;
    final availability = switch (freshness) {
      RateFreshness.fresh when failed => 'Используется сохранённый курс',
      RateFreshness.fresh => 'Актуальны',
      RateFreshness.cached => 'Сохранены на устройстве',
      RateFreshness.stale => 'Курсы устарели',
      RateFreshness.unavailable => 'Нет сохранённых курсов',
    };
    final progress =
        rates.isRefreshing && !MediaQuery.disableAnimationsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _Group(
          children: <Widget>[
            _InfoRow(label: 'Состояние', value: availability),
            _InfoRow(label: 'Источник', value: 'Центральный банк Узбекистана'),
            _InfoRow(
              label: 'Курсы на дату',
              value: effective == null
                  ? '—'
                  : MoneyFormatter.formatDeadlineRu(effective.toUtc()),
            ),
            _InfoRow(
              label: 'Обновлены',
              value: retrieved == null
                  ? 'Ещё не загружались'
                  : _refreshDate(retrieved),
            ),
          ],
        ),
        const SizedBox(height: NexusSpacing.md),
        OutlinedButton.icon(
          key: const ValueKey<String>('settings-refresh-rates'),
          onPressed: rates.isRefreshing
              ? null
              : () => unawaited(rates.refreshRates()),
          style: OutlinedButton.styleFrom(
            foregroundColor: context.nexusColors.textPrimary,
            side: BorderSide(color: context.nexusColors.hairline),
            minimumSize: const Size(double.infinity, 48),
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
          ),
          icon: progress
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 1.8),
                )
              : const Icon(Icons.refresh_rounded, size: 18),
          label: Text(rates.isRefreshing ? 'Обновление…' : 'Обновить курсы'),
        ),
        if (rates.lastError != null) ...[
          const SizedBox(height: NexusSpacing.sm),
          Semantics(
            liveRegion: true,
            child: Text(
              rates.hasAnyCachedRates
                  ? rates.lastError!
                  : 'Обновление не удалось. Курсов пока нет',
              style: context.nexusType.bodySmall,
            ),
          ),
        ],
      ],
    );
  }

  static String _refreshDate(DateTime value) {
    final local = value.toLocal();
    final date = MoneyFormatter.formatDeadlineRu(local);
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$date, $hour:$minute';
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final stackLabels = MediaQuery.textScalerOf(context).scale(13) > 17;
    final title = Text(label, style: context.nexusType.bodySmall);
    final content = Text(
      value,
      textAlign: stackLabels ? TextAlign.start : TextAlign.end,
      style: context.nexusType.bodySmall.copyWith(
        color: context.nexusColors.textPrimary,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: NexusSpacing.lg,
        vertical: NexusSpacing.md,
      ),
      child: stackLabels
          ? Align(
              alignment: Alignment.centerLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [title, const SizedBox(height: 4), content],
              ),
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 2, child: title),
                const SizedBox(width: NexusSpacing.md),
                Expanded(flex: 3, child: content),
              ],
            ),
    );
  }
}

class _PrivacyNotes extends StatelessWidget {
  const _PrivacyNotes();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        'Цели, операции и планы хранятся на этом устройстве. '
        'Пополнения и снятия вы записываете вручную.',
        style: context.nexusType.bodyMedium,
      ),
      SizedBox(height: 8),
      Text(
        'NEXUS PIG не подключается к банковским счетам, '
        'не хранит и не переводит деньги.',
        style: context.nexusType.bodyMedium,
      ),
      SizedBox(height: 8),
      Text(
        'Для обновления курсов приложение обращается к Центральному '
        'банку Узбекистана. Запрос не содержит ваших финансовых записей.',
        style: context.nexusType.bodyMedium,
      ),
    ],
  );
}

class _ExportBlock extends StatelessWidget {
  const _ExportBlock({
    required this.available,
    required this.state,
    required this.message,
    required this.onExport,
  });

  final bool available;
  final _ExportState state;
  final String? message;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    final working = state == _ExportState.working;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (available) ...[
          Text(
            'Экспорт может содержать личные письма себе в будущее.',
            style: context.nexusType.bodySmall,
          ),
          const SizedBox(height: NexusSpacing.sm),
        ],
        FilledButton.icon(
          key: const ValueKey<String>('settings-export'),
          onPressed: available && !working ? onExport : null,
          style: FilledButton.styleFrom(
            backgroundColor: context.nexusColors.ctaBackground,
            foregroundColor: context.nexusColors.ctaForeground,
            disabledBackgroundColor: context.nexusColors.surfaceHighlight,
            disabledForegroundColor: context.nexusColors.textMuted,
            minimumSize: const Size(double.infinity, 48),
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
            textStyle: const TextStyle(
              fontFamily: NexusTypography.sansFamily,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          icon: working && !MediaQuery.disableAnimationsOf(context)
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.download_rounded, size: 18),
          label: Text(working ? 'Подготовка экспорта…' : 'Экспорт в JSON'),
        ),
        const SizedBox(height: NexusSpacing.sm),
        Text(
          available
              ? 'Файл содержит цели, операции с историческими курсами, версии '
                    'планов и настройки. Фотографии целей в файл не входят '
                    'и из него не восстанавливаются — только отметка, что фото '
                    'было.'
              : 'Выбор места сохранения доступен в настольной версии',
          style: context.nexusType.bodySmall,
        ),
        if (message != null) ...[
          const SizedBox(height: NexusSpacing.sm),
          Semantics(
            liveRegion: true,
            child: Text(
              message!,
              key: const ValueKey<String>('settings-export-message'),
              style: context.nexusType.bodySmall.copyWith(
                color: state == _ExportState.failed
                    ? context.nexusColors.textPrimary
                    : context.nexusColors.primary,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _AboutSection extends StatelessWidget {
  const _AboutSection({required this.info});

  final AppInfo? info;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: <Widget>[
      _Group(
        children: <Widget>[
          const _InfoRow(label: 'Приложение', value: 'NEXUS PIG'),
          _InfoRow(label: 'Версия', value: info?.versionLabel ?? '…'),
          _InfoRow(label: 'Ядро Rust', value: info?.rustCoreVersion ?? '…'),
          const _InfoRow(
            label: 'Технологии',
            value: 'Flutter, Dart, Rust, flutter_rust_bridge, SQLite',
          ),
        ],
      ),
      const SizedBox(height: NexusSpacing.sm),
      Text(
        'Независимая копилка с локальным хранением. Курсы предоставляет '
        'Центральный банк Узбекистана.',
        style: context.nexusType.bodyMedium,
      ),
      const SizedBox(height: 8),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: () => showLicensePage(
            context: context,
            applicationName: 'NEXUS PIG',
            applicationVersion: info?.versionLabel,
          ),
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          child: const Text('Лицензии компонентов'),
        ),
      ),
    ],
  );
}
