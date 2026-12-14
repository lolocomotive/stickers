import 'dart:async';

import 'package:flutter/material.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/sound/sound_player.dart';

/// Rebuilds when the sound at [path] starts, advances or stops, and stops it when removed.
class _PlaybackBuilder extends StatefulWidget {
  const _PlaybackBuilder({required this.path, required this.builder});

  final String path;
  final Widget Function(BuildContext context, SoundPlayer? player) builder;

  @override
  State<_PlaybackBuilder> createState() => _PlaybackBuilderState();
}

class _PlaybackBuilderState extends State<_PlaybackBuilder> {
  /// Not right away, as others may be listening, which can't be rebuilt while this is.
  void _stop(String path) => scheduleMicrotask(() => StickerSounds.stop(path));

  @override
  void didUpdateWidget(_PlaybackBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) _stop(oldWidget.path);
  }

  @override
  void dispose() {
    _stop(widget.path);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: StickerSounds.changes,
      builder: (context, _) {
        final player = StickerSounds.playerOf(widget.path);
        if (player == null) return widget.builder(context, null);
        return ListenableBuilder(listenable: player, builder: (context, _) => widget.builder(context, player));
      },
    );
  }
}

/// Marks a sticker with a sound, and plays it when tapped.
class StickerSoundBadge extends StatelessWidget {
  const StickerSoundBadge(this.path, {super.key});

  final String path;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return _PlaybackBuilder(
      path: path,
      builder: (context, player) => Semantics(
        button: true,
        label: player == null ? l10n.playSound : l10n.stopSound,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => StickerSounds.toggle(path),
          // Larger than it looks, so that it's easy to tap.
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 6, 6),
            child: Container(
              width: 26,
              height: 26,
              decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.black54),
              child: Icon(player == null ? Icons.volume_up : Icons.stop, size: 18, color: Colors.white),
            ),
          ),
        ),
      ),
    );
  }
}

/// Formats a short [duration], like "1.5s".
String formatSeconds(Duration duration) => "${(duration.inMilliseconds / 1000).toStringAsFixed(1)}s";
