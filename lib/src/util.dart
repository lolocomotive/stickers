import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/data/storage.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/dialogs/progress_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pack_issues.dart';
import 'package:whatsapp_stickers_plus/exceptions.dart';
import 'package:whatsapp_stickers_plus/whatsapp_stickers.dart';

int counter = 0;

/// Generates an UID based on current time.
/// Hacky but should work
String uid() {
  return sha256
      .convert(utf8.encode("${counter++}#${DateTime.timestamp().microsecondsSinceEpoch}"))
      .toString()
      .substring(0, 16);
}

bool isValidURL(String input) {
  final url = Uri.tryParse(input);
  if (url == null) return false;
  if (url.scheme != "http" && url.scheme != "https") return false;
  if (url.host.isEmpty) return false;
  return url.isAbsolute;
}

String? titleValidator(String? value, BuildContext context) {
  if (value == null || value.isEmpty) {
    return AppLocalizations.of(context)!.pleaseEnterTitle;
  }
  if (value.length > WhatsappStickerLimits.maxTextLength) {
    return AppLocalizations.of(context)!.titleTooLong(WhatsappStickerLimits.maxTextLength);
  }
  return null;
}

String? authorValidator(String? value, BuildContext context) {
  if (value == null || value.isEmpty) {
    return AppLocalizations.of(context)!.pleaseEnterAuthor;
  }
  if (value.length > WhatsappStickerLimits.maxTextLength) {
    return AppLocalizations.of(context)!.authorTooLong(WhatsappStickerLimits.maxTextLength);
  }
  return null;
}

extension DirectoryCopy on Directory {
  Future<void> copy(String targetPath) async {
    await Directory(targetPath).create(recursive: true);
    final String sourcePath = absolute.path;
    await for (final item in list(recursive: true)) {
      String relativePath = item.path.replaceFirst(sourcePath, '');
      if (relativePath.startsWith(Platform.pathSeparator)) {
        relativePath = relativePath.substring(1);
      }
      final String newPath = '$targetPath${Platform.pathSeparator}$relativePath';
      if (item is Directory) {
        await Directory(newPath).create(recursive: true);
      } else if (item is File) {
        await item.copy(newPath);
      }
    }
  }
}

/// Sends [pack] to WhatsApp, and explains what is wrong if that isn't possible.
Future<void> sendToWhatsapp(StickerPack pack) async {
  final l10n = AppLocalizations.of(navigatorKey.currentContext!)!;
  final String message;
  try {
    await pack.sendToWhatsapp();
    return;
  } on WhatsappStickersAlreadyAddedException {
    // Not really an error
    return;
  } on WhatsappStickersCancelledException {
    // The user decided to cancel - no need to inform
    return;
  } on WhatsappStickersInvalidPackException catch (e) {
    debugPrint(e.toString());
    message = describePackIssues(l10n, e.issues);
  } on WhatsappStickersNotInstalledException {
    message = l10n.whatsappNotInstalled;
  } on WhatsappStickersRejectedException catch (e) {
    debugPrint(e.toString());
    final reason = e.isGeneric ? l10n.whatsappRejectedPackUnknown : l10n.whatsappRejectedPack(e.cause!);
    // The minimum is set by WhatsApp's servers, so it can't be checked beforehand
    message = pack.stickers.length < 3 ? "$reason\n\n${l10n.whatsappMayNeed3Stickers}" : reason;
  } on PlatformException catch (e, st) {
    debugPrint("$e\n$st");
    message = e.message ?? e.code;
  } catch (e, st) {
    debugPrint("$e\n$st");
    message = e.toString();
  }
  final context = navigatorKey.currentContext;
  if (context == null || !context.mounted) return;
  showDialog(
    context: context,
    builder: (_) => ErrorDialog(title: l10n.couldnTAddStickerPack, message: message),
  );
}

/// Closes the page or dialog that contains [context], and what is above it.
///
/// Returns false if it's already being closed, after which nothing else must be closed either. This happens when
/// something is shared with the app, which goes back to the home page.
bool closeRoute(BuildContext context, [Object? result]) {
  final route = ModalRoute.of(context);
  if (route == null || !route.isActive) return false;
  Navigator.of(context)
    ..popUntil((other) => other == route)
    ..pop(result);
  return true;
}

/// Runs [export] and reports the outcome with a snackbar, or an error dialog if it throws.
Future<void> exportWithFeedback(BuildContext context, Future<bool> Function() export) async {
  try {
    final success = await export();
    if (success && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.exportComplete),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  } catch (e) {
    if (!context.mounted) return;
    showDialog(
      context: context,
      builder: (context) => ErrorDialog(
        title: AppLocalizations.of(context)!.couldntExportSticker,
        message: e.toString(),
      ),
    );
  }
}

/// Imports the packs in the files at [paths] behind a progress dialog, then reports what was added with a snackbar.
///
/// Files that can't be imported are reported with a dialog. All of them are deleted if they are temporary.
Future<void> importPacksWithProgress(NavigatorState navigator, List<String> paths) async {
  final imported = <StickerPack>[];
  for (final path in paths) {
    try {
      if (!navigator.mounted) return;
      if (!isSupportedPack(path)) {
        await showUnsupportedFormatDialog(navigator.context);
        continue;
      }
      imported.addAll(
        await runWithProgress(
          navigator,
          title: AppLocalizations.of(navigator.context)!.importing,
          task: (onProgress) => importPack(File(path), onProgress: onProgress),
        ),
      );
      homeState?.update();
    } catch (e, st) {
      debugPrint("Couldn't import $path: $e\n$st");
      // Some packs of the file may have been added.
      homeState?.update();
      if (!navigator.mounted) return;
      await showDialog<void>(
        context: navigator.context,
        builder: (context) => ErrorDialog(
          title: AppLocalizations.of(context)!.couldntImportPack,
          message: AppLocalizations.of(context)!.checkPack,
        ),
      );
    } finally {
      await deleteTemporaryFile(path);
    }
  }
  if (imported.isEmpty || !navigator.mounted) return;
  ScaffoldMessenger.of(navigator.context).showSnackBar(
    SnackBar(
      content: Text(
        AppLocalizations.of(navigator.context)!.packsImported(imported.length, imported.first.title),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      behavior: SnackBarBehavior.floating,
    ),
  );
}

/// Zips [packs] behind a progress dialog, then opens the share sheet.
Future<void> exportPacksWithProgress(
  BuildContext context,
  List<StickerPack> packs, {
  required bool includeEditData,
}) async {
  if (packs.isEmpty) return;
  await exportWithFeedback(
    context,
    () => withExportDirectory((exportDir) async {
      final zip = await runWithProgress(
        Navigator.of(context, rootNavigator: true),
        title: AppLocalizations.of(context)!.exporting,
        task: (onProgress) =>
            createPacksZip(packs, exportDir, includeEditData: includeEditData, onProgress: onProgress),
      );
      await SharePlus.instance.share(ShareParams(files: [XFile(zip.path)]));
      return true;
    }),
  );
}

/// Converts [stickers] to [format] behind a progress dialog, then opens the share sheet.
Future<void> exportStickersWithProgress(
  BuildContext context,
  List<Sticker> stickers,
  StickerFormat format, {
  String? packTitle,
}) async {
  await withExportDirectory((exportDir) async {
    final List<XFile> files;
    try {
      files = await runWithProgress(
        Navigator.of(context, rootNavigator: true),
        title: AppLocalizations.of(context)!.exporting,
        task: (onProgress) => convertStickers(
          stickers,
          exportDir,
          format: format,
          packTitle: packTitle,
          onProgress: (progress, current) =>
              onProgress(progress, stickers.length > 1 ? "$current/${stickers.length}" : null),
        ),
      );
    } catch (e, st) {
      debugPrint("Sticker export failed: $e");
      debugPrintStack(stackTrace: st);
      if (!context.mounted) return;
      showDialog(
        context: context,
        builder: (context) => ErrorDialog(
          title: AppLocalizations.of(context)!.couldntExportSticker,
          message: e.toString(),
        ),
      );
      return;
    }
    if (files.isEmpty || !context.mounted) return;
    await exportWithFeedback(context, () async {
      await SharePlus.instance.share(ShareParams(files: files));
      return true;
    });
  });
}

int colCount(double width) {
  if (width < 500) {
    return 3;
  } else if (width < 800) {
    return 6;
  } else {
    return 9;
  }
}

const Set<String> supportedVideoExtensions = {
  'mp4',
  'm4v',
  'mov',
  'mkv',
  'webm',
  '3gp',
  'avi',
};

const Set<String> supportedImageExtensions = {
  'png',
  'jpg',
  'jpeg',
  'webp',
  'bmp',
  'gif',
};

const Set<String> supportedPackExtensions = {
  'zip',
  'wastickers',
  'stickify',
};

bool _hasExtension(String filePath, Set<String> extensions) {
  final parts = filePath.toLowerCase().split('.');
  return parts.length >= 2 && extensions.contains(parts.last);
}

bool isSupportedVideo(String filePath) => _hasExtension(filePath, supportedVideoExtensions);

bool isSupportedImage(String filePath) => _hasExtension(filePath, supportedImageExtensions);

bool isGif(String filePath) => _hasExtension(filePath, const {'gif'});

bool isSupportedPack(String filePath) => _hasExtension(filePath, supportedPackExtensions);

Future<void> showUnsupportedFormatDialog(BuildContext context) {
  return showDialog(
    context: context,
    builder: (context) => ErrorDialog(
      title: AppLocalizations.of(context)!.unrecognizedFormat,
      message: AppLocalizations.of(context)!.checkIfFileValid,
    ),
  );
}
