import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/exchange/state/exchange_rate_controller.dart';
import 'package:nexus_pig/features/settings/data/data_export_service.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/features/settings/state/settings_controller.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

/// Interface, display currency, exchange rates, privacy and export, about.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.exchangeRates,
    required this.appInfo,
    required this.exportService,
    required this.exportPicker,
  });

  final SettingsController settings;
  final ExchangeRateController exchangeRates;
  final Future<AppInfo> appInfo;

  /// Null when the app runs without local SQLite storage.
  final DataExportService? exportService;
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
      final path = await widget.exportPicker.pickSavePath(
        service.suggestedFileName(),
      );
      if (path == null) {
        if (mounted) setState(() => _exportState = _ExportState.idle);
        return;
      }
      ExportSummary summary;
      try {
        summary = await service.writeTo(path);
      } on ExportTargetExistsException {
        if (!mounted) return;
        final replace = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            backgroundColor: NexusColors.elevatedSurface,
            title: const Text(
              'Файл уже существует',
              style: NexusTypography.headlineMedium,
            ),
            content: Text(
              'Заменить «${_fileName(path)}» новым экспортом?',
              style: NexusTypography.bodyMedium,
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
        if (replace != true) {
          if (mounted) setState(() => _exportState = _ExportState.idle);
          return;
        }
        summary = await service.writeTo(path, overwrite: true);
      }
      if (!mounted) return;
      setState(() {
        _exportState = _ExportState.done;
        _exportMessage =
            'Сохранено: ${_fileName(summary.path)} · '
            'целей ${summary.goals}, операций ${summary.transactions}, '
            'планов ${summary.plans}';
      });
    } on ExportWriteException catch (error) {
      _fail('Не удалось сохранить файл: ${error.message}');
    } on UnimplementedError {
      _fail('Сохранение файла не поддерживается на этом устройстве');
    } catch (_) {
      _fail('Не удалось подготовить экспорт. Данные не изменены');
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _exportState = _ExportState.failed;
      _exportMessage = message;
    });
  }

  static String _fileName(String path) {
    final parts = path.split(RegExp(r'[\\/]'));
    return parts.isEmpty ? path : parts.last;
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final horizontal = width >= 390 ? NexusSpacing.xl : NexusSpacing.lg;
    final systemReduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        widget.settings,
        widget.exchangeRates,
      ]),
      builder: (context, _) {
        final settings = widget.settings.settings;
        final rates = widget.exchangeRates;
        // The app-level MediaQuery already includes the in-app override;
        // only a system request makes the switch read-only.
        final systemForced = systemReduced && !settings.reduceMotion;
        return SafeArea(
          bottom: false,
          child: ListView(
            key: const PageStorageKey<String>('settings-list'),
            padding: EdgeInsets.fromLTRB(
              horizontal,
              NexusSpacing.md,
              horizontal,
              NexusSpacing.xxxl,
            ),
            children: <Widget>[
              const Text('Настройки', style: NexusTypography.headlineMedium),
              const SizedBox(height: 2),
              const Text(
                'Хранятся на устройстве',
                style: NexusTypography.monoMeta,
              ),
              if (widget.settings.error != null) ...[
                const SizedBox(height: NexusSpacing.md),
                Text(
                  widget.settings.error!,
                  style: NexusTypography.bodySmall.copyWith(
                    color: NexusColors.error,
                  ),
                ),
              ],
              const _SectionLabel('Интерфейс'),
              _Group(
                children: <Widget>[
                  _SwitchRow(
                    key: const ValueKey<String>('settings-animations'),
                    title: 'Анимации',
                    subtitle:
                        'Заливка копилки, появление карточек и праздник цели',
                    value: settings.decorativeAnimations,
                    onChanged: widget.settings.setDecorativeAnimations,
                  ),
                  _SwitchRow(
                    key: const ValueKey<String>('settings-reduce-motion'),
                    title: 'Уменьшить движение',
                    subtitle: systemForced
                        ? 'Включено в системных настройках устройства'
                        : 'Переходы и анимации без движения',
                    value: settings.reduceMotion || systemForced,
                    onChanged: systemForced
                        ? null
                        : widget.settings.setReduceMotion,
                  ),
                  _SwitchRow(
                    key: const ValueKey<String>('settings-haptics'),
                    title: 'Тактильный отклик',
                    subtitle: 'На устройствах с вибромотором',
                    value: settings.haptics,
                    onChanged: widget.settings.setHaptics,
                  ),
                ],
              ),
              const _SectionLabel('Валюта отображения'),
              _CurrencyChoice(
                selected: settings.displayCurrency,
                onSelected: (currency) {
                  unawaited(widget.settings.setDisplayCurrency(currency));
                  rates.setDisplayCurrencyOverride(currency);
                },
              ),
              const SizedBox(height: NexusSpacing.sm),
              Text(
                settings.displayCurrency != null && !rates.hasAnyCachedRates
                    ? 'Курсов пока нет, поэтому суммы показываются в валюте цели'
                    : 'Меняет только показ сумм на главном экране. Валюта учёта '
                          'целей, операции и курсы прошлых операций не меняются',
                style: NexusTypography.caption,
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
      child: Text(text, style: NexusTypography.sectionLabel),
    ),
  );
}

/// Rows on one surface separated by hairlines.
class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: NexusColors.surface,
      borderRadius: NexusRadii.borderMd,
      border: Border.all(color: NexusColors.hairline),
    ),
    child: Column(
      children: <Widget>[
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0)
            const Divider(
              height: 1,
              indent: NexusSpacing.lg,
              color: NexusColors.hairline,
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
  Widget build(BuildContext context) => MergeSemantics(
    child: InkWell(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      borderRadius: NexusRadii.borderMd,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          NexusSpacing.lg,
          NexusSpacing.md,
          NexusSpacing.sm,
          NexusSpacing.md,
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: NexusTypography.bodyMedium.copyWith(
                      color: onChanged == null
                          ? NexusColors.textSecondary
                          : NexusColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(subtitle, style: NexusTypography.caption),
                ],
              ),
            ),
            const SizedBox(width: NexusSpacing.sm),
            Switch(
              value: value,
              onChanged: onChanged,
              activeThumbColor: NexusColors.ctaForeground,
              activeTrackColor: NexusColors.primary,
              inactiveThumbColor: NexusColors.textSecondary,
              inactiveTrackColor: NexusColors.surfaceHighlight,
            ),
          ],
        ),
      ),
    ),
  );
}

class _CurrencyChoice extends StatelessWidget {
  const _CurrencyChoice({required this.selected, required this.onSelected});

  final CurrencyDto? selected;
  final ValueChanged<CurrencyDto?> onSelected;

  static const _options = <(CurrencyDto?, String)>[
    (null, 'Валюта цели'),
    (CurrencyDto.uzs, 'UZS'),
    (CurrencyDto.usd, 'USD'),
    (CurrencyDto.eur, 'EUR'),
  ];

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: NexusColors.surface,
      borderRadius: NexusRadii.borderMd,
      border: Border.all(color: NexusColors.hairline),
    ),
    child: Row(
      children: <Widget>[
        for (final (currency, label) in _options)
          Expanded(
            flex: currency == null ? 2 : 1,
            child: Semantics(
              selected: currency == selected,
              inMutuallyExclusiveGroup: true,
              button: true,
              child: InkWell(
                key: ValueKey<String>(
                  'settings-currency-${currency?.name ?? 'goal'}',
                ),
                onTap: () => onSelected(currency),
                borderRadius: NexusRadii.borderSm,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: currency == selected
                        ? NexusColors.surfaceHighlight
                        : Colors.transparent,
                    borderRadius: NexusRadii.borderSm,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        label,
                        style:
                            (currency == null
                                    ? NexusTypography.bodySmall
                                    : NexusTypography.monoMeta)
                                .copyWith(
                                  color: currency == selected
                                      ? NexusColors.textPrimary
                                      : NexusColors.textSecondary,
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

class _RatesSection extends StatelessWidget {
  const _RatesSection({required this.rates});

  final ExchangeRateController rates;

  @override
  Widget build(BuildContext context) {
    final retrieved = rates.latestRetrievedAt;
    final effective = rates.latestEffectiveAt;
    final freshness = rates.freshnessFor(CurrencyDto.usd, CurrencyDto.uzs);
    final String availability = switch (freshness) {
      RateFreshness.fresh => 'Актуальны',
      RateFreshness.cached => 'Сохранены, работают без сети',
      RateFreshness.stale => 'Устарели, нужно подтверждение при операции',
      RateFreshness.unavailable => 'Нет сохранённых курсов',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _Group(
          children: <Widget>[
            _InfoRow(label: 'Источник', value: 'Центральный банк Узбекистана'),
            _InfoRow(
              label: 'Курсы на дату',
              value: effective == null
                  ? '—'
                  : MoneyFormatter.formatDeadlineRu(effective.toLocal()),
            ),
            _InfoRow(
              label: 'Обновлены',
              value: retrieved == null
                  ? 'Ещё не загружались'
                  : MoneyFormatter.formatTransactionDateTimeRu(retrieved),
            ),
            _InfoRow(label: 'Состояние', value: availability),
          ],
        ),
        if (rates.lastError != null) ...[
          const SizedBox(height: NexusSpacing.sm),
          Text(
            rates.lastError!,
            style: NexusTypography.bodySmall.copyWith(color: NexusColors.error),
          ),
        ],
        const SizedBox(height: NexusSpacing.md),
        OutlinedButton.icon(
          key: const ValueKey<String>('settings-refresh-rates'),
          onPressed: rates.isRefreshing
              ? null
              : () => unawaited(rates.refreshRates()),
          style: OutlinedButton.styleFrom(
            foregroundColor: NexusColors.textPrimary,
            side: const BorderSide(color: NexusColors.hairline),
            minimumSize: const Size(double.infinity, 48),
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
          ),
          icon: rates.isRefreshing
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 1.8),
                )
              : const Icon(Icons.refresh_rounded, size: 18),
          label: Text(rates.isRefreshing ? 'Обновление…' : 'Обновить курсы'),
        ),
        const SizedBox(height: NexusSpacing.xs),
        Text(
          'Запрос уходит на сайт ЦБ РУз. Других сетевых запросов приложение '
          'не делает',
          style: NexusTypography.caption.copyWith(color: NexusColors.textMuted),
        ),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: NexusSpacing.lg,
      vertical: NexusSpacing.md,
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(flex: 2, child: Text(label, style: NexusTypography.bodySmall)),
        const SizedBox(width: NexusSpacing.md),
        Expanded(
          flex: 3,
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: NexusTypography.bodySmall.copyWith(
              color: NexusColors.textPrimary,
            ),
          ),
        ),
      ],
    ),
  );
}

class _PrivacyNotes extends StatelessWidget {
  const _PrivacyNotes();

  static const _notes = <String>[
    'Цели, операции и планы хранятся только на этом устройстве',
    'Банковские счета не подключаются, деньги не переводятся',
    'Каждое пополнение и снятие вы записываете вручную',
    'Для курсов приложение обращается к сайту Центрального банка '
        'Узбекистана. Ваши данные туда не отправляются',
  ];

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      for (final note in _notes)
        Padding(
          padding: const EdgeInsets.only(bottom: NexusSpacing.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.only(top: 7, right: NexusSpacing.md),
                child: SizedBox(
                  width: 4,
                  height: 4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: NexusColors.textMuted,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  note,
                  style: NexusTypography.bodySmall.copyWith(
                    color: NexusColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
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
        FilledButton.icon(
          key: const ValueKey<String>('settings-export'),
          onPressed: available && !working ? onExport : null,
          style: FilledButton.styleFrom(
            backgroundColor: NexusColors.ctaBackground,
            foregroundColor: NexusColors.ctaForeground,
            disabledBackgroundColor: NexusColors.surfaceHighlight,
            disabledForegroundColor: NexusColors.textMuted,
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
          icon: working
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.download_rounded, size: 18),
          label: const Text('Экспорт в JSON'),
        ),
        const SizedBox(height: NexusSpacing.sm),
        Text(
          available
              ? 'Цели, все операции с историческими курсами и версии планов. '
                    'Вы сами выбираете, куда сохранить файл. Фотографии целей '
                    'в экспорт не входят'
              : 'Экспорт доступен при локальном хранении данных',
          style: NexusTypography.caption,
        ),
        if (message != null) ...[
          const SizedBox(height: NexusSpacing.sm),
          Semantics(
            liveRegion: true,
            child: Text(
              message!,
              key: const ValueKey<String>('settings-export-message'),
              style: NexusTypography.bodySmall.copyWith(
                color: state == _ExportState.failed
                    ? NexusColors.error
                    : NexusColors.primary,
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
      const Text(
        'Личная копилка с локальным хранением. Расчёты денег выполняет ядро '
        'на Rust в целых числах. Сборка для личного использования, '
        'не опубликована',
        style: NexusTypography.caption,
      ),
    ],
  );
}
