import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';

/// Native, quiet Stage 02 bottom navigation bar.
///
/// Navigation for Home, Goals, History and Settings.
class NexusBottomNavBar extends StatelessWidget {
  const NexusBottomNavBar({
    super.key,
    required this.activeIndex,
    required this.onSelectTab,
  });

  final int activeIndex;
  final ValueChanged<int> onSelectTab;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: context.nexusColors.navSurface,
        border: Border(top: BorderSide(color: context.nexusColors.navHairline)),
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
                      onTap: () => onSelectTab(0),
                    ),
                  ),
                  Expanded(
                    child: _NavItem(
                      icon: Icons.track_changes_rounded,
                      label: 'Цели',
                      isActive: activeIndex == 1,
                      onTap: () => onSelectTab(1),
                    ),
                  ),
                  Expanded(
                    child: _NavItem(
                      icon: Icons.history_rounded,
                      label: 'История',
                      isActive: activeIndex == 2,
                      onTap: () => onSelectTab(2),
                    ),
                  ),
                  Expanded(
                    child: _NavItem(
                      icon: Icons.settings_outlined,
                      label: 'Настройки',
                      inactiveColor: context.nexusColors.textMuted,
                      isActive: activeIndex == 3,
                      onTap: () => onSelectTab(3),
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
    required this.onTap,
    this.inactiveColor,
  });

  final IconData icon;
  final String label;
  final bool isActive;
  final VoidCallback onTap;
  final Color? inactiveColor;

  @override
  Widget build(BuildContext context) {
    final duration = NexusMotion.resolve(
      context,
      const Duration(milliseconds: 180),
    );
    final foreground = isActive
        ? context.nexusColors.textPrimary
        : inactiveColor ?? context.nexusColors.textSecondary;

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
            color: isActive ? context.nexusColors.primary : Colors.transparent,
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(2),
            ),
          ),
        ),
        const Spacer(),
        Icon(icon, size: 20, color: foreground),
        const SizedBox(height: 4),
        // Keeps the full label with large text on narrow phones: unchanged
        // when it fits, otherwise scaled down just enough instead of "…".
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              maxLines: 1,
              style: TextStyle(
                fontFamily: NexusTypography.sansFamily,
                fontSize: 11,
                fontWeight: isActive ? FontWeight.w500 : FontWeight.w400,
                color: foreground,
              ),
            ),
          ),
        ),
        const Spacer(),
      ],
    );

    return Semantics(
      selected: isActive,
      button: true,
      label: label,
      child: InkWell(onTap: onTap, child: content),
    );
  }
}
