import 'dart:async';

import 'package:flutter/material.dart';
import 'package:stickers/src/dialogs/app_dialog.dart';

/// Faster tasks don't show a dialog, which would only flash.
const _delay = Duration(milliseconds: 300);

/// Runs [task], behind a dialog with its progress if it takes long.
///
/// The task is given a function to report its progress, from 0 to 1, along with a text to show below it if needed. The
/// dialog is closed when this returns, or throws what [task] did.
Future<T> runWithProgress<T>(
  NavigatorState navigator, {
  required String title,
  required Future<T> Function(void Function(double progress, [String? details]) onProgress) task,
}) async {
  final state = ValueNotifier<(double?, String?)>((null, null));
  DialogRoute<void>? route;
  final timer = Timer(_delay, () {
    if (!navigator.mounted) return;
    navigator.push(
      route = DialogRoute<void>(
        context: navigator.context,
        barrierDismissible: false,
        builder: (_) => _ProgressDialog(title: title, state: state),
      ),
    );
  });
  try {
    return await task((progress, [details]) {
      // Archives with a single file report 0 / 0.
      if (progress.isFinite) state.value = (progress.clamp(0.0, 1.0), details);
    });
  } finally {
    timer.cancel();
    // The dialog is gone if the app was opened with another file meanwhile.
    if (route case final route? when route.isActive) {
      route.isCurrent ? navigator.pop() : navigator.removeRoute(route);
    }
  }
}

class _ProgressDialog extends StatelessWidget {
  const _ProgressDialog({required this.title, required this.state});

  final String title;
  final ValueNotifier<(double?, String?)> state;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AppDialog(
        title: Text(title),
        content: ValueListenableBuilder(
          valueListenable: state,
          builder: (context, value, _) {
            final (progress, details) = value;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(value: progress),
                if (details != null) ...[
                  const SizedBox(height: 12),
                  Text(details, textAlign: TextAlign.center),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
