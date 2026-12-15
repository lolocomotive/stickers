import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:stickers/src/checker_painter.dart';
import 'package:stickers/src/data/sticker_previews.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/widgets/sticker_player.dart';

/// Shows a sticker in a list, over a checkerboard showing its transparency.
///
/// Animated stickers only play while they can be seen, unless that is turned off in the settings. Others are decoded at
/// the size they are displayed at.
class StickerThumbnail extends StatefulWidget {
  final File file;

  /// Displayed width and height. When null, the incoming constraints are used.
  final double? targetSize;

  const StickerThumbnail({
    super.key,
    required this.file,
    this.targetSize,
  });

  @override
  State<StickerThumbnail> createState() => _StickerThumbnailState();
}

class _StickerThumbnailState extends State<StickerThumbnail> {
  late bool _isAnimated = StickerPreviews.isAnimated(widget.file);

  @override
  void didUpdateWidget(StickerThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    _isAnimated = StickerPreviews.isAnimated(widget.file);
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        painter: CheckerPainter(context),
        child: _isAnimated
            ? SizedBox.square(
                dimension: widget.targetSize,
                child: AnimatedSticker(key: ValueKey(widget.file.path), file: widget.file),
              )
            : _buildStill(context),
      ),
    );
  }

  Widget _buildStill(BuildContext context) {
    final targetSize = widget.targetSize;
    if (targetSize != null) return _buildImage(context, targetSize, targetSize);

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.hasBoundedWidth ? constraints.maxWidth : null;
        final h = constraints.hasBoundedHeight ? constraints.maxHeight : null;
        return _buildImage(context, w, h);
      },
    );
  }

  Widget _buildImage(BuildContext context, double? w, double? h) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    // WhatsApp stickers are standard 512x512.
    // Calculate decode size based on physical display pixels.
    // Setting only cacheWidth preserves the image's aspect ratio.
    int? cacheW;
    int? cacheH;
    if (w != null && w.isFinite && w > 0) {
      cacheW = (w * dpr).round().clamp(1, 512);
    } else if (h != null && h.isFinite && h > 0) {
      cacheH = (h * dpr).round().clamp(1, 512);
    }

    return Image.file(
      widget.file,
      width: w,
      height: h,
      fit: BoxFit.contain,
      cacheWidth: cacheW,
      cacheHeight: cacheH,
      filterQuality: FilterQuality.medium,
      errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
    );
  }
}

/// Plays the preview of the animated sticker [file] (see [StickerPreviews]), or shows its first frame until it exists.
/// If playing is turned off in the settings, it only shows the first frame of the sticker itself.
///
/// Only plays while it is in view and the page isn't covered by another page or a dialog.
class AnimatedSticker extends StatefulWidget {
  const AnimatedSticker({super.key, required this.file});

  final File file;

  @visibleForTesting
  static StickerPlayer Function(String path) createPlayer = StickerPlayer.new;

  @override
  State<AnimatedSticker> createState() => AnimatedStickerState();
}

class AnimatedStickerState extends State<AnimatedSticker> {
  late final StickerPlayer player;
  File? _preview;

  /// False while the preview is being created, as playing many full size stickers is too slow.
  bool _canPlay = false;

  /// The scrollables around this widget.
  final _scrollables = <ScrollableState>[];
  final _positions = <ScrollPosition>[];
  bool _checkScheduled = false;

  @override
  void initState() {
    super.initState();
    _preview = _findPreview();
    player = AnimatedSticker.createPlayer((_preview ?? widget.file).path);
    _canPlay = _preview != null;
    if (!_canPlay) _createPreview();
    settings.animateStickers.addListener(_onSettingChanged);
  }

  /// Previews are only needed to play.
  File? _findPreview() => settings.animateStickers.value ? StickerPreviews.of(widget.file.path) : null;

  /// Shows the preview if it must be used and exists, or the sticker itself.
  void _reopen() {
    _preview = _findPreview();
    _canPlay = _preview != null;
    player.open((_preview ?? widget.file).path);
    if (!_canPlay) _createPreview();
  }

  void _onSettingChanged() {
    _reopen();
    _scheduleCheck();
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scrollables = <ScrollableState>[];
    for (var s = Scrollable.maybeOf(context); s != null; s = Scrollable.maybeOf(s.context)) {
      scrollables.add(s);
    }
    final positions = [for (final s in scrollables) s.position];
    if (!listEquals(positions, _positions)) {
      _unsubscribe();
      _scrollables.addAll(scrollables);
      for (final position in positions) {
        _positions.add(position..addListener(_scheduleCheck));
      }
    }
    // So this is called when the page gets covered or uncovered.
    ModalRoute.isCurrentOf(context);
    _scheduleCheck();
  }

  @override
  void didUpdateWidget(AnimatedSticker oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The file was overwritten, which removes its preview.
    if (_findPreview()?.path != _preview?.path) _reopen();
    _scheduleCheck();
  }

  @override
  void dispose() {
    settings.animateStickers.removeListener(_onSettingChanged);
    _unsubscribe();
    player.dispose();
    super.dispose();
  }

  void _unsubscribe() {
    for (final position in _positions) {
      position.removeListener(_scheduleCheck);
    }
    _positions.clear();
    _scrollables.clear();
  }

  /// Positions notify before the layout they cause, so the check waits for the end of the frame.
  void _scheduleCheck() {
    if (_checkScheduled) return;
    _checkScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkScheduled = false;
      if (!mounted) return;
      // There is no route while being dragged.
      if (!settings.animateStickers.value) {
        player.isPlaying = false;
        return;
      }
      final isVisible = (ModalRoute.isCurrentOf(context) ?? true) && _isInView();
      player.isPlaying = isVisible && _canPlay;
      // The preview is needed before those of the stickers out of view.
      if (isVisible && !_canPlay) StickerPreviews.create(widget.file.path);
    });
  }

  /// Lists also build the items just outside of their view.
  bool _isInView() {
    final box = context.findRenderObject() as RenderBox;
    for (final scrollable in _scrollables) {
      final viewport = scrollable.context.findRenderObject();
      if (viewport is! RenderBox || !viewport.hasSize) continue;
      final rect = MatrixUtils.transformRect(box.getTransformTo(viewport), Offset.zero & box.size);
      if (!rect.overlaps(Offset.zero & viewport.size)) return false;
    }
    return true;
  }

  Future<void> _createPreview() async {
    if (!settings.animateStickers.value) return;
    final path = widget.file.path;
    final preview = await StickerPreviews.create(path);
    if (!mounted || widget.file.path != path || _canPlay || !settings.animateStickers.value) return;
    _preview = preview;
    _canPlay = true;
    if (preview != null) player.open(preview.path);
    _scheduleCheck();
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _PlayerPainter(player), size: Size.infinite);
}

class _PlayerPainter extends CustomPainter {
  _PlayerPainter(this.player) : super(repaint: player);

  final StickerPlayer player;

  @override
  void paint(Canvas canvas, Size size) => player.paint(canvas, size);

  @override
  bool shouldRepaint(_PlayerPainter oldDelegate) => false;
}
