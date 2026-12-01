/// A private letter is loaded only for an explicit edit or reveal.
class FutureMeLetter {
  const FutureMeLetter({
    required this.body,
    required this.createdAt,
    required this.updatedAt,
    this.revealedAt,
  });

  static const maxLength = 1000;

  final String body;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? revealedAt;
}

/// Goal lists and summaries carry timestamps only, never the letter text.
typedef FutureMeStatus = ({DateTime createdAt, DateTime? revealedAt});

/// A goal form can leave its letter unchanged, save text or explicitly clear it.
class FutureMeEdit {
  const FutureMeEdit(this.body);
  final String? body;
}
