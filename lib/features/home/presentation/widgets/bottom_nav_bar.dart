import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';

/// Native, quiet Stage 02 bottom navigation bar.
///
/// "Главная" (0) and "Цели" (1) are active interactive tabs; "История" and
/// "Настройки" remain muted and inform the user honestly on tap.
class NexusBottomNavBar extends StatelessWidget {
  const NexusBottomNavBar({
    super.key,
    required this.activeIndex,
    required this.onSelectTab,
    required this.onUpcomingTap,
  });

  final int activeIndex;
  final ValueChanged<int> onSelectTab;
  final void Function(String tabLabel, String stageLabel) onUpcomingTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: NexusColors.navSurface,
        border: Border(top: BorderSide(color: NexusColors.navHairline)),
      ),
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SizedBox(
              height: 60,
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: _NavItem(
                      icon: Icons.home_rounded,
                      label: 'Главная',
                      isActive: activeIndex == 0,
                      isEnabled: true,
                      onTap: () => onSelectTab(0),
                    ),
                  ),
                  Expanded(
                    child: _NavItem(
                      icon: Icons.track_changes_rounded,
                      label: 'Цели',
                      isActive: activeIndex == 1,
                      isEnabled: true,
                      onTap: () => onSelectTab(1),
                    ),
                  ),
                  Expanded(
                    child: _NavItem(
                      icon: Icons.history_rounded,
                      label: 'История',
                      isActive: false,
                      isEnabled: false,
                      onTap: () => onUpcomingTap('История', 'Этап 06'),
                    ),
                  ),
                  Expanded(
                    child: _NavItem(
                      icon: Icons.settings_outlined,
                      label: 'Настройки',
                      isActive: false,
                      isEnabled: false,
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
    required this.isEnabled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool isActive;
  final bool isEnabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final duration = NexusMotion.resolve(
      context,
      const Duration(milliseconds: 180),
    );
    final iconColor = isActive
        ? NexusColors.textPrimary
        : isEnabled
            ? NexusColors.textSecondary
            : NexusColors.navInactive;
    final textColor = isActive
        ? NexusColors.textPrimary
        : isEnabled
            ? NexusColors.textSecondary
            : NexusColors.navInactive;

    final content = Column(
      mainAxisAlignment: MainAxisAlignment.start,
      children: <Widget>[
        // Crisp animated 20x2 emerald active top rail indicator.
        AnimatedContainer(
          duration: duration,
          curve: NexusMotion.curve,
          width: isActive ? 20 : 0,
          height: 2,
          decoration: BoxDecoration(
            color: isActive ? NexusColors.primary : Colors.transparent,
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(2),
            ),
          ),
        ),
        const Spacer(),
        Icon(icon, size: 20, color: iconColor),
        const SizedBox(height: 4),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: NexusTypography.sansFamily,
            fontSize: 11,
            fontWeight: isActive ? FontWeight.w500 : FontWeight.w400,
            color: textColor,
          ),
        ),
        const Spacer(),
      ],
    );

    return Semantics(
      selected: isActive,
      button: true,
      enabled: isEnabled,
      label: isEnabled ? label : '$label (запланировано на будущий этап)',
      child: InkWell(
        onTap: onTap,
        child: content,
      ),
    );
  }
}
