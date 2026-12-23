import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:stickers/generated/intl/app_localizations.dart';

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
  // Not a text field of Flutter, which runs out of memory with large GIFs.
  static const _channel = MethodChannel("de.loicezt.stickers/keyboard_gif");

  bool _hasFailed = false;
  bool _isClosing = false;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler(_onCall);
    _invoke("show");
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    _invoke("hide");
    super.dispose();
  }

  Future<void> _invoke(String method) async {
    try {
      await _channel.invokeMethod<void>(method);
    } catch (e) {
      debugPrint("Couldn't $method the keyboard for GIFs: $e");
    }
  }

  /// Called with the path of the GIF, or null if it couldn't be saved.
  Future<void> _onCall(MethodCall call) async {
    if (call.method != "received") throw MissingPluginException();
    final path = call.arguments as String?;
    if (path == null) {
      if (mounted) setState(() => _hasFailed = true);
    } else if (mounted && !_isClosing && ModalRoute.of(context)!.isCurrent) {
      _isClosing = true;
      Navigator.of(context).pop(path);
    } else {
      // Closed by the user meanwhile.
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
            // Shows the keyboard again if it was hidden.
            GestureDetector(
              onTap: () => _invoke("show"),
              child: InputDecorator(
                isFocused: true,
                isEmpty: true,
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
            ),
          ],
        ),
      ),
    );
  }
}
