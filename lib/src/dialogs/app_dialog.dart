import 'package:flutter/material.dart';

/// An [AlertDialog] that fits on small screens, also with a keyboard in landscape mode and long texts.
class AppDialog extends StatelessWidget {
  const AppDialog({super.key, this.title, this.content, this.actions, this.contentPadding});

  final Widget? title;

  /// Must not scroll, as it's scrolled together with the title.
  final Widget? content;
  final List<Widget>? actions;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height - MediaQuery.viewInsetsOf(context).vertical;
    final isLow = height < 320;
    return AlertDialog(
      scrollable: true,
      insetPadding: isLow ? const EdgeInsets.symmetric(horizontal: 40, vertical: 4) : null,
      actionsPadding: isLow ? const EdgeInsets.fromLTRB(24, 0, 24, 4) : null,
      title: title,
      content: content,
      contentPadding: contentPadding,
      actions: actions,
    );
  }
}
