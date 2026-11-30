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
      child: Padding(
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
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: NexusColors.textMuted.withValues(alpha: 0.45),
                  borderRadius: NexusRadii.borderPill,
                ),
              ),
            ),
            const SizedBox(height: NexusSpacing.xl),
            const Text(
              'Этап 03 · Скоро',
              style: NexusTypography.monoAccent,
            ),
            const SizedBox(height: NexusSpacing.sm),
            const Text(
              'Добавление пополнений',
              style: NexusTypography.headlineMedium,
            ),
            const SizedBox(height: NexusSpacing.sm),
            const Text(
              'Запись пополнений и обновление прогресса целей запланированы на Этап 03. Сейчас вы можете создавать и хранить цели локально (Этап 02), а все расчёты выполняются в Rust.',
              style: NexusTypography.bodyMedium,
            ),
            const SizedBox(height: NexusSpacing.lg),
            Container(
              padding: const EdgeInsets.all(NexusSpacing.md),
              decoration: BoxDecoration(
                color: NexusColors.surface,
                borderRadius: const BorderRadius.all(Radius.circular(12)),
                border: Border.all(color: NexusColors.hairline),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    Icons.shield_outlined,
                    size: 18,
                    color: NexusColors.textSecondary,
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
              child: SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: NexusColors.ctaBackground,
                    foregroundColor: NexusColors.ctaForeground,
                    minimumSize: const Size(double.infinity, 50),
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.all(Radius.circular(12)),
                    ),
                    textStyle: const TextStyle(
                      fontFamily: NexusTypography.sansFamily,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                    elevation: 0,
                  ),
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
