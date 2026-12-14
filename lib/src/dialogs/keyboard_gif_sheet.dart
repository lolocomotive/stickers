import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/util.dart';

/// Lets the user choose a GIF with their keyboard. Returns its path, the caller must delete it.
Future<String?> pickKeyboardGif(BuildContext context) => showModalBottomSheet<String>(
  context: context,
  showDragHandle: true,
  // So that it can be above the keyboard.
  isScrollControlled: true,
  builder: (_) => const KeyboardGifSheet(),
);

class KeyboardGifSheet extends StatefulWidget {
  const KeyboardGifSheet({super.key});

  @override
  State<KeyboardGifSheet> createState() => _KeyboardGifSheetState();
}

class _KeyboardGifSheetState extends State<KeyboardGifSheet> {
  bool _isSaving = false;
  bool _hasFailed = false;

  Future<void> _insert(KeyboardInsertedContent content) async {
    if (_isSaving) return;
    if (!content.hasData) {
      setState(() => _hasFailed = true);
      return;
    }
    _isSaving = true;
    final path = "$tempDir/keyboard_${uid()}.gif";
    try {
      await File(path).writeAsBytes(content.data!);
    } on FileSystemException catch (e) {
      debugPrint("Couldn't save the GIF: $e");
      _isSaving = false;
      if (mounted) setState(() => _hasFailed = true);
      return;
    }
    if (mounted) {
      Navigator.of(context).pop(path);
    } else {
      File(path).delete().ignore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.keyboardGif, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            TextField(
              autofocus: true,
              // Only GIFs, no text.
              inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r"[\s\S]"))],
              contentInsertionConfiguration: ContentInsertionConfiguration(
                allowedMimeTypes: const ["image/gif"],
                onContentInserted: _insert,
              ),
              decoration: InputDecoration(
                filled: true,
                prefixIcon: const Icon(Icons.gif_box_outlined),
                hintText: l10n.keyboardGifHint,
                helperText: l10n.keyboardGifHelp,
                helperMaxLines: 3,
                errorText: _hasFailed ? l10n.couldntLoadMedia : null,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
