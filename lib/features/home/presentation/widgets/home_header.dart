import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/home/presentation/widgets/nexus_pig_logo.dart';

/// Top brand header with geometric N/pig logo, title, tagline, and disabled
/// settings button (planned for Stage 06).
class HomeHeader extends StatelessWidget {
  const HomeHeader({super.key, required this.onSettingsTap});

  final VoidCallback onSettingsTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        const NexusPigLogo(size: 42),
        const SizedBox(width: NexusSpacing.md),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                'NEXUS PIG',
                style: NexusTypography.brandWordmark,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              SizedBox(height: 2),
              Text(
                'Save smarter. Dream bigger.',
                style: NexusTypography.brandTagline,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        const SizedBox(width: NexusSpacing.sm),
        Semantics(
          button: true,
          enabled: false,
          label: 'Настройки (недоступно на Этапе 01, запланировано на Этап 06)',
          child: Tooltip(
            message: 'Настройки — Этап 06',
            child: Material(
              color: NexusColors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: NexusRadii.borderMd,
                side: const BorderSide(color: NexusColors.border),
              ),
              child: InkWell(
                onTap: onSettingsTap,
                borderRadius: NexusRadii.borderMd,
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Stack(
                    alignment: Alignment.center,
                    children: <Widget>[
                      Icon(
                        Icons.tune_rounded,
                        size: 20,
                        color: NexusColors.textMuted.withValues(alpha: 0.78),
                      ),
                      Positioned(
                        right: 7,
                        bottom: 7,
                        child: Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            color: NexusColors.background,
                            shape: BoxShape.circle,
                            border: Border.all(color: NexusColors.border),
                          ),
                          child: const Icon(
                            Icons.lock_outline_rounded,
                            size: 9,
                            color: NexusColors.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
