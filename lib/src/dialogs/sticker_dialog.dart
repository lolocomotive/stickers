import 'package:flutter/material.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/checker_painter.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/delete_confirm_dialog.dart';
import 'package:stickers/src/dialogs/export_sticker_dialog.dart';
import 'package:stickers/src/pages/crop_page.dart';
import 'package:stickers/src/sound/sticker_playback.dart';
import 'package:stickers/src/util.dart';
import 'package:stickers/src/widgets/sticker_view.dart';

/// Shows a sticker like WhatsApp does, with its sound when it's tapped, and what can be done with it.
class StickerDialog extends StatefulWidget {
  final StickerPack pack;
  final int index;

  const StickerDialog(this.pack, this.index, {super.key});

  @override
  State<StickerDialog> createState() => _StickerDialogState();
}

class _StickerDialogState extends State<StickerDialog> {
  late final _sticker = widget.pack.stickers[widget.index];
  final _playback = StickerPlayback();

  @override
  void initState() {
    super.initState();
    _playback.setSound(_sticker.sound);
  }

  @override
  void dispose() {
    _playback.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Dialog(
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildSticker(l10n),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: l10n.deleteSticker,
                      color: theme.colorScheme.error,
                      onPressed: _delete,
                      icon: const Icon(Icons.delete_outline),
                    ),
                    IconButton(
                      tooltip: l10n.exportSticker,
                      onPressed: _export,
                      icon: const Icon(Icons.share),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: FilledButton.icon(
                          onPressed: _edit,
                          icon: const Icon(Icons.edit),
                          label: Text(l10n.edit, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSticker(AppLocalizations l10n) {
    return ListenableBuilder(
      listenable: _playback,
      builder: (context, sticker) => Semantics(
        button: _playback.hasSound,
        label: !_playback.hasSound ? null : (_playback.isPlaying ? l10n.stopSound : l10n.playSound),
        child: GestureDetector(
          onTap: !_playback.hasSound
              ? null
              : () => _playback.isPlaying ? _playback.stop() : _playback.play(from: Duration.zero),
          child: Stack(
            children: [
              sticker!,
              if (_playback.hasSound)
                Positioned(
                  right: 12,
                  bottom: 12,
                  child: CircleAvatar(
                    backgroundColor: Colors.black54,
                    foregroundColor: Colors.white,
                    child: Icon(_playback.isPlaying ? Icons.stop : Icons.volume_up),
                  ),
                ),
              if (_playback.isPlaying)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: LinearProgressIndicator(
                    value: _playback.position.inMicroseconds / _playback.duration.inMicroseconds,
                    backgroundColor: Colors.transparent,
                  ),
                ),
            ],
          ),
        ),
      ),
      child: CustomPaint(
        painter: CheckerPainter(context),
        child: StickerView(path: _sticker.source, playback: _playback),
      ),
    );
  }

  void _edit() {
    _playback.stop();
    // The sticker image is the background when there is no editor data, or
    // when it can't be loaded.
    Navigator.of(context).pushNamed(
      "/edit",
      arguments: EditArguments(
        pack: widget.pack,
        index: widget.index,
        type: widget.pack.animated ? .video : .picture,
        mediaPath: _sticker.source,
        editorData: _sticker.editorData,
      ),
    );
  }

  Future<void> _export() async {
    _playback.stop();
    final format = await showDialog<StickerFormat>(
      context: context,
      builder: (context) => const ExportStickerDialog(),
    );
    if (format == null || !mounted) return;
    await exportStickersWithProgress(context, [_sticker], format, packTitle: widget.pack.title);
  }

  Future<void> _delete() async {
    _playback.stop();
    final isConfirmed = await showDialog<bool>(
      context: context,
      builder: (context) => DeleteConfirmDialog.titled(AppLocalizations.of(context)!.deleteSticker),
    );
    if (isConfirmed != true || !mounted) return;
    widget.pack.stickers.remove(_sticker);
    // Older versions used a sticker as tray icon.
    if (_sticker.source == widget.pack.trayIcon) widget.pack.trayIcon = null;
    Navigator.of(context).pop();
    // Only deleted once packs.json no longer refers to them.
    await widget.pack.onEdit();
    await deleteStickerFiles(_sticker);
  }
}
