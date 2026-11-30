import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/home/presentation/widgets/nexus_pig_logo.dart';

/// Compact top brand header with flat architectural N-pig glyph, wordmark,
/// quiet tagline, and a minimal 48x48 settings button (planned for Stage 06).
class HomeHeader extends StatelessWidget {
  const HomeHeader({super.key, required this.onSettingsTap});

  final VoidCallback onSettingsTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        const NexusPigLogo(size: 34),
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
            child: InkResponse(
              onTap: onSettingsTap,
              radius: 24,
              child: const SizedBox(
                width: 48,
                height: 48,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Icon(
                    Icons.tune_rounded,
                    size: 20,
                    color: NexusColors.textMuted,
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
