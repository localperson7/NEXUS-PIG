import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_theme.dart';
import 'package:nexus_pig/core/theme/nexus_theme_id.dart';

/// Maps a startup exception to a short Russian explanation.
///
/// The raw exception text is deliberately never shown or logged: it can
/// contain file paths or database fragments.
String describeStartupFailure(Object error) {
  final text = error.toString().toLowerCase();
  if (error is UnsupportedError && text.contains('понижение')) {
    return 'Данные сохранены более новой версией NEXUS PIG. '
        'Установите актуальную версию приложения.';
  }
  if (text.contains('disk is full') ||
      text.contains('database or disk is full') ||
      text.contains('no space left') ||
      text.contains('sqlite_full')) {
    return 'На устройстве не хватает свободного места. '
        'Освободите память и повторите попытку.';
  }
  if (text.contains('malformed') ||
      text.contains('not a database') ||
      text.contains('file is encrypted') ||
      text.contains('corrupt')) {
    return 'Файл с вашими данными не удалось прочитать. '
        'Не удаляйте приложение и не очищайте его данные — '
        'сначала сделайте копию.';
  }
  if (text.contains('locked') || text.contains('busy')) {
    return 'Файл с данными занят другой копией NEXUS PIG. '
        'Закройте её и повторите попытку.';
  }
  return 'Не удалось открыть данные приложения. '
      'Закройте NEXUS PIG и откройте его снова.';
}

/// Minimal screen shown when the app cannot finish starting.
///
/// Nothing is deleted, reset or recreated on this path: the stored records stay
/// exactly as they were and the user can retry.
class StartupFailureApp extends StatefulWidget {
  const StartupFailureApp({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;
  final Future<void> Function() onRetry;

  @override
  State<StartupFailureApp> createState() => _StartupFailureAppState();
}

class _StartupFailureAppState extends State<StartupFailureApp> {
  bool _retrying = false;

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    await widget.onRetry();
    if (mounted) setState(() => _retrying = false);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'NEXUS PIG',
      theme: NexusTheme.forTheme(NexusThemeId.emerald),
      home: Builder(
        builder: (context) {
          final colors = context.nexusColors;
          return Scaffold(
            backgroundColor: colors.background,
            body: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Padding(
                    padding: const EdgeInsets.all(NexusSpacing.xl),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Icon(
                          Icons.lock_outline_rounded,
                          size: 32,
                          color: colors.primary,
                        ),
                        const SizedBox(height: NexusSpacing.lg),
                        Text(
                          'Не удалось открыть данные',
                          key: const ValueKey<String>('startup-failure-title'),
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(color: colors.textPrimary),
                        ),
                        const SizedBox(height: NexusSpacing.md),
                        Text(
                          widget.message,
                          key: const ValueKey<String>(
                            'startup-failure-message',
                          ),
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: colors.textSecondary),
                        ),
                        const SizedBox(height: NexusSpacing.md),
                        Text(
                          'Ваши записи не изменены и не удалены.',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: colors.textSecondary),
                        ),
                        const SizedBox(height: NexusSpacing.xl),
                        SizedBox(
                          width: double.infinity,
                          height: 50,
                          child: FilledButton(
                            key: const ValueKey<String>(
                              'startup-failure-retry',
                            ),
                            style: FilledButton.styleFrom(
                              backgroundColor: colors.ctaBackground,
                              foregroundColor: colors.ctaForeground,
                            ),
                            onPressed: _retrying ? null : _retry,
                            child: Text(_retrying ? 'Повторяем…' : 'Повторить'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
