import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:whatsapp_stickers_plus/whatsapp_stickers.dart';

/// Explains [issues] and how to fix them, grouping the stickers that share one.
String describePackIssues(AppLocalizations l10n, List<StickerPackIssue> issues) {
  // Issues described the same way are only listed once.
  final stickersByText = <String, List<int>>{};
  for (final issue in issues) {
    final stickers = stickersByText.putIfAbsent(_describe(l10n, issue.type), () => []);
    if (issue.stickerIndex != null) stickers.add(issue.stickerIndex! + 1);
  }
  return [
    for (final MapEntry(key: text, value: stickers) in stickersByText.entries)
      stickers.isEmpty ? text : "${l10n.issueStickers(stickers.length, stickers.join(", "))}: $text",
  ].join("\n\n");
}

String _describe(AppLocalizations l10n, StickerPackIssueType type) {
  const maxText = WhatsappStickerLimits.maxTextLength;
  return switch (type) {
    .emptyName => l10n.pleaseEnterTitle,
    .nameTooLong => l10n.titleTooLong(maxText),
    .emptyPublisher => l10n.pleaseEnterAuthor,
    .publisherTooLong => l10n.authorTooLong(maxText),
    .invalidIdentifier || .emptyImageDataVersion => l10n.issueInvalidPackData,
    .tooFewStickers => l10n.youNeedAtLeast1Sticker,
    .tooManyStickers => l10n.youCanTHaveMoreThan30Stickers,
    .trayNotFound || .trayTooLarge || .trayUnsupportedFormat || .trayWrongDimensions => l10n.issueTray,
    .stickerNotFound => l10n.issueNotFound,
    .stickerNotWebp || .stickerCorrupted => l10n.issueCorrupted,
    .stickerTooLarge => l10n.issueTooLarge,
    .stickerWrongDimensions => l10n.issueWrongDimensions,
    .stickerNotAnimated => l10n.issueNotAnimated,
    .stickerAnimated => l10n.issueAnimated,
    .stickerFrameTooShort => l10n.issueFrameTooShort,
    .stickerAnimationTooLong => l10n.issueAnimationTooLong,
    .tooManyEmojis => l10n.issueTooManyEmojis,
    .soundNotFound ||
    .soundTooLarge ||
    .soundUnsupportedFormat ||
    .soundCorrupted ||
    .soundTooLong ||
    .soundHasEditList => l10n.issueSound,
  };
}
