import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';

/// Native, quiet Stage 01 bottom navigation bar.
///
/// Active destination uses a crisp 20x2 emerald top rail indicator without
/// bulky pill backgrounds; upcoming destinations remain muted and inform the
/// user honestly on tap.
class NexusBottomNavBar extends StatelessWidget {
  const NexusBottomNavBar({super.key, required this.onUpcomingTap});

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
    final content = Column(
      mainAxisAlignment: MainAxisAlignment.start,
      children: <Widget>[
        // Crisp 20x2 emerald active top rail indicator.
        Container(
          width: 20,
          height: 2,
          decoration: BoxDecoration(
            color: isActive ? NexusColors.primary : Colors.transparent,
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(2),
            ),
          ),
        ),
        const Spacer(),
        Icon(
          icon,
          size: 20,
          color: isActive ? NexusColors.textPrimary : NexusColors.navInactive,
        ),
        const SizedBox(height: 4),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: NexusTypography.sansFamily,
            fontSize: 11,
            fontWeight: isActive ? FontWeight.w500 : FontWeight.w400,
            color: isActive ? NexusColors.textPrimary : NexusColors.navInactive,
          ),
        ),
        const Spacer(),
      ],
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
        child: content,
      ),
    );
  }
}
