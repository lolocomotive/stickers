import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:stickers/generated/intl/app_localizations.dart';

/// A small field for the emojis of a sticker, which only accepts valid ones.
class EmojiField extends StatelessWidget {
  const EmojiField({super.key, required this.controller, this.isEnabled = true});

  final TextEditingController controller;
  final bool isEnabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = AppLocalizations.of(context)!.associatedEmojis;
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        label: label,
        child: SizedBox(
          width: 116,
          height: 40,
          child: TextField(
            controller: controller,
            enabled: isEnabled,
            inputFormatters: const [_EmojiFormatter()],
            onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
            textAlign: TextAlign.center,
            textAlignVertical: TextAlignVertical.center,
            style: theme.textTheme.titleMedium,
            decoration: InputDecoration(
              filled: true,
              fillColor: theme.colorScheme.surfaceContainerHighest,
              contentPadding: const EdgeInsets.only(right: 8),
              prefixIcon: const Icon(Icons.add_reaction_outlined, size: 20),
              prefixIconConstraints: const BoxConstraints(minWidth: 36),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
            ),
          ),
        ),
      ),
    );
  }
}

/// Removes everything but emojis, and the first ones if there are more than WhatsApp allows.
class _EmojiFormatter extends TextInputFormatter {
  const _EmojiFormatter();

  static const _maxCount = 3;

  static final _emoji = RegExp(
    r"(©|®|[ -㌀]|\ud83c[퀀-\udfff]|\ud83d[퀀-\udfff]|\ud83e[퀀-\udfff])",
  );

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final emojis = newValue.text.characters.where(_emoji.hasMatch).toList();
    final text = emojis.skip(emojis.length > _maxCount ? emojis.length - _maxCount : 0).join();
    if (text == newValue.text) return newValue;
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}
