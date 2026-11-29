import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';

/// Refined Stage 01 dark bottom navigation bar.
///
/// Only "Главная" is active; upcoming tabs ("Цели", "История", "Настройки")
/// are clearly presented as disabled/locked and inform the user honestly.
class NexusBottomNavBar extends StatelessWidget {
  const NexusBottomNavBar({super.key, required this.onUpcomingTap});

  final void Function(String tabLabel, String stageLabel) onUpcomingTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: NexusColors.surface,
        border: Border(top: BorderSide(color: NexusColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: NexusSpacing.sm,
                vertical: NexusSpacing.sm,
              ),
              child: Row(
                children: <Widget>[
                  const Expanded(
                    child: _NavItem(
                      icon: Icons.home_rounded,
                      label: 'Главная',
                      isActive: true,
                    ),
                  ),
                  Expanded(
                    child: _NavItem(
                      icon: Icons.track_changes_rounded,
                      label: 'Цели',
                      isActive: false,
                      onTap: () => onUpcomingTap('Цели', 'Этап 02'),
                    ),
                  ),
                  Expanded(
                    child: _NavItem(
                      icon: Icons.history_rounded,
                      label: 'История',
                      isActive: false,
                      onTap: () => onUpcomingTap('История', 'Этап 04'),
                    ),
                  ),
                  Expanded(
                    child: _NavItem(
                      icon: Icons.settings_outlined,
                      label: 'Настройки',
                      isActive: false,
                      onTap: () => onUpcomingTap('Настройки', 'Этап 06'),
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
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.isActive,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final bool isActive;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
            decoration: BoxDecoration(
              color: isActive
                  ? NexusColors.primary.withValues(alpha: 0.16)
                  : Colors.transparent,
              borderRadius: NexusRadii.borderPill,
              border: isActive
                  ? Border.all(
                      color: NexusColors.primary.withValues(alpha: 0.35),
                    )
                  : null,
            ),
            child: Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                Icon(
                  icon,
                  size: 21,
                  color: isActive
                      ? NexusColors.brightAccent
                      : NexusColors.textMuted.withValues(alpha: 0.65),
                ),
                if (!isActive)
                  Positioned(
                    right: -6,
                    top: -3,
                    child: Icon(
                      Icons.lock_outline_rounded,
                      size: 10,
                      color: NexusColors.textMuted.withValues(alpha: 0.72),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
              color: isActive
                  ? NexusColors.textPrimary
                  : NexusColors.textMuted.withValues(alpha: 0.72),
            ),
          ),
        ],
      ),
    );

    if (isActive) {
      return Semantics(
        selected: true,
        button: true,
        label: label,
        child: content,
      );
    }

    return Semantics(
      button: true,
      enabled: false,
      label: '$label (недоступно на Этапе 01)',
      child: InkWell(
        onTap: onTap,
        borderRadius: NexusRadii.borderMd,
        child: content,
      ),
    );
  }
}
