import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_theme_id.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/settings/state/settings_controller.dart';

class ThemePreferenceTile extends StatelessWidget {
  const ThemePreferenceTile({super.key, required this.settings});

  final SettingsController settings;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: settings.activeTheme,
    builder: (context, selected, _) => ListTile(
      key: const ValueKey('open-theme-picker'),
      minTileHeight: 56,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: _ThemePreview(theme: selected),
      title: Text(
        'Цветовая тема',
        style: context.nexusType.bodyMedium.copyWith(
          color: context.nexusColors.textPrimary,
        ),
      ),
      subtitle: Text(selected.label, style: context.nexusType.bodySmall),
      trailing: Icon(
        Icons.chevron_right_rounded,
        color: context.nexusColors.textSecondary,
      ),
      onTap: () => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        sheetAnimationStyle: NexusMotion.decorativeDisabled(context)
            ? AnimationStyle.noAnimation
            : null,
        builder: (_) => _ThemePicker(settings: settings),
      ),
    ),
  );
}

class _ThemePicker extends StatefulWidget {
  const _ThemePicker({required this.settings});

  final SettingsController settings;

  @override
  State<_ThemePicker> createState() => _ThemePickerState();
}

class _ThemePickerState extends State<_ThemePicker> {
  bool _closing = false;

  void _close([NexusThemeId? theme]) {
    if (_closing || ModalRoute.of(context)?.isCurrent != true) return;
    _closing = true;
    if (theme != null) unawaited(widget.settings.setColorTheme(theme));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => Material(
    color: context.nexusColors.elevatedSurface,
    borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
    clipBehavior: Clip.antiAlias,
    child: SafeArea(
      top: false,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 0, 4),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      'Цветовая тема',
                      style: context.nexusType.headlineMedium,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Закрыть',
                  onPressed: _close,
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          ListenableBuilder(
            listenable: widget.settings,
            builder: (context, _) {
              final error = widget.settings.error;
              if (error == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: context.nexusType.bodySmall.copyWith(
                      color: context.nexusColors.error,
                    ),
                  ),
                ),
              );
            },
          ),
          ValueListenableBuilder(
            valueListenable: widget.settings.activeTheme,
            builder: (context, selected, _) => Column(
              children: [
                for (final theme in NexusThemeId.values)
                  _ThemeChoice(
                    key: ValueKey('theme-${theme.storageId}'),
                    theme: theme,
                    selected: selected == theme,
                    onTap: () => _close(theme),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _ThemeChoice extends StatefulWidget {
  const _ThemeChoice({
    super.key,
    required this.theme,
    required this.selected,
    required this.onTap,
  });

  final NexusThemeId theme;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_ThemeChoice> createState() => _ThemeChoiceState();
}

class _ThemeChoiceState extends State<_ThemeChoice> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.nexusColors;
    return Semantics(
      checked: widget.selected,
      inMutuallyExclusiveGroup: true,
      child: ListTile(
        title: Text(widget.theme.label, style: context.nexusType.titleMedium),
        minTileHeight: 56,
        shape: RoundedRectangleBorder(
          borderRadius: NexusRadii.borderMd,
          side: _focused
              ? BorderSide(color: colors.primary, width: 2)
              : BorderSide.none,
        ),
        selected: widget.selected,
        selectedTileColor: colors.surfaceHighlight,
        leading: _ThemePreview(theme: widget.theme),
        trailing: widget.selected
            ? Icon(Icons.check_rounded, color: colors.primary)
            : const SizedBox(width: 24),
        onTap: widget.onTap,
        onFocusChange: (focused) => setState(() => _focused = focused),
      ),
    );
  }
}

/// Shows the canvas, a raised surface and the fill color of a theme.
class _ThemePreview extends StatelessWidget {
  const _ThemePreview({required this.theme});

  final NexusThemeId theme;

  @override
  Widget build(BuildContext context) {
    final preview = NexusColors.forTheme(theme);
    return ExcludeSemantics(
      child: Container(
        width: 40,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: preview.background,
          borderRadius: NexusRadii.borderSm,
          border: Border.all(
            color: context.nexusColors.textMuted.withValues(alpha: 0.55),
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: preview.surfaceHighlight,
            borderRadius: const BorderRadius.all(Radius.circular(3)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
            child: SizedBox(
              width: 20,
              height: 4,
              child: ColoredBox(color: preview.primary),
            ),
          ),
        ),
      ),
    );
  }
}
