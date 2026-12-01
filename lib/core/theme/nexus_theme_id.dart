/// Stable identifiers stored in SQLite and exported with the user's settings.
enum NexusThemeId {
  emerald('emerald', 'Emerald'),
  amethyst('amethyst', 'Amethyst'),
  crimson('crimson', 'Crimson'),
  ocean('ocean', 'Ocean'),
  monochrome('monochrome', 'Monochrome');

  const NexusThemeId(this.storageId, this.label);

  final String storageId;
  final String label;

  static NexusThemeId fromStorage(String? value) {
    for (final theme in values) {
      if (theme.storageId == value) return theme;
    }
    return emerald;
  }
}
