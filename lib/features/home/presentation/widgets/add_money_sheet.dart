import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';

/// Opens the honest Stage 01 bottom sheet for the "Добавить деньги" action.
Future<void> showAddMoneySheet(BuildContext context) {
  final duration = NexusMotion.resolve(context, NexusMotion.sheetOpen);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: NexusColors.elevatedSurface,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    sheetAnimationStyle: AnimationStyle(
      duration: duration,
      reverseDuration: duration,
    ),
    builder: (sheetContext) => const _AddMoneySheetContent(),
  );
}

class _AddMoneySheetContent extends StatelessWidget {
  const _AddMoneySheetContent();

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          NexusSpacing.xl,
          NexusSpacing.md,
          NexusSpacing.xl,
          NexusSpacing.xl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // Drag handle.
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: NexusColors.textMuted.withValues(alpha: 0.5),
                  borderRadius: NexusRadii.borderPill,
                ),
              ),
            ),
            const SizedBox(height: NexusSpacing.xl),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: NexusColors.primary.withValues(alpha: 0.14),
                borderRadius: NexusRadii.borderPill,
                border: Border.all(
                  color: NexusColors.primary.withValues(alpha: 0.35),
                ),
              ),
              child: Text(
                'Этап 03 • Скоро',
                style: NexusTypography.labelBold.copyWith(
                  color: NexusColors.brightAccent,
                ),
              ),
            ),
            const SizedBox(height: NexusSpacing.md),
            const Text(
              'Добавление пополнений',
              style: NexusTypography.headlineMedium,
            ),
            const SizedBox(height: NexusSpacing.sm),
            const Text(
              'Запись пополнений и обновление прогресса целей запланированы на Этап 03. Сейчас вы смотрите предпросмотр Главного экрана (Этап 01) с расчётами в Rust.',
              style: NexusTypography.bodyMedium,
            ),
            const SizedBox(height: NexusSpacing.lg),
            Container(
              padding: const EdgeInsets.all(NexusSpacing.md),
              decoration: BoxDecoration(
                color: NexusColors.background,
                borderRadius: NexusRadii.borderMd,
                border: Border.all(color: NexusColors.border),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    Icons.shield_outlined,
                    size: 18,
                    color: NexusColors.primary,
                  ),
                  SizedBox(width: NexusSpacing.sm),
                  Expanded(
                    child: Text(
                      'NEXUS PIG — локальный виртуальный трекер накоплений. Приложение не хранит и не переводит реальные деньги.',
                      style: NexusTypography.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: NexusSpacing.xl),
            PressableScale(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: double.infinity,
                  minHeight: 52,
                ),
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Понятно'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
