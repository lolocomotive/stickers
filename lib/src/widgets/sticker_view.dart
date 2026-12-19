import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:stickers/src/sound/sticker_playback.dart';
import 'package:whatsapp_stickers_plus/whatsapp_stickers.dart';

/// Shows the sticker at [path]. If it's animated, it follows [playback] and tells it its duration.
class StickerView extends StatefulWidget {
  const StickerView({super.key, required this.path, required this.playback});

  final String path;
  final StickerPlayback playback;

  @override
  State<StickerView> createState() => _StickerViewState();
}

class _StickerViewState extends State<StickerView> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((_) => _update());
  ui.ImmutableBuffer? _buffer;
  ui.Codec? _codec;
  bool _isStill = false;
  bool _isUpdating = false;

  /// The duration of all frames.
  Duration _duration = Duration.zero;

  ui.Image? _shown;

  /// When the shown frame started.
  Duration _shownAt = Duration.zero;

  /// The frame after the shown one, and when it starts.
  ui.FrameInfo? _next;
  Duration _nextAt = Duration.zero;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final bytes = await File(widget.path).readAsBytes();
      final info = WebpInfo.parse(bytes);
      _duration = Duration(milliseconds: info.totalDuration);
      if (info.isAnimated && _duration > Duration.zero) {
        final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
        if (!mounted) return buffer.dispose();
        _buffer = buffer;
        widget.playback.animationDuration = _duration;
        _ticker.start();
        return;
      }
    } catch (e) {
      debugPrint("Couldn't animate ${widget.path}: $e");
    }
    if (mounted) setState(() => _isStill = true);
  }

  /// Shows the frame of the current time. Frames can only be decoded one after the other.
  Future<void> _update() async {
    if (_isUpdating) return;
    _isUpdating = true;
    try {
      while (mounted) {
        final time = widget.playback.animationTime;
        // The time of a sound can go back a bit when it's corrected.
        final isBehind = time + const Duration(milliseconds: 100) < _shownAt;
        if (_codec == null || isBehind || time > _nextAt + _duration) {
          await _restart(time);
          if (!mounted) return;
        }
        final next = _next ??= await _codec!.getNextFrame();
        if (!mounted) {
          _disposeNext();
          return;
        }
        if (_shown != null && widget.playback.animationTime < _nextAt) return;
        final previous = _shown;
        setState(() => _shown = next.image);
        previous?.dispose();
        _shownAt = _nextAt;
        _nextAt += next.duration;
        _next = null;
      }
    } catch (e) {
      debugPrint("Couldn't decode ${widget.path}: $e");
      _ticker.stop();
      if (mounted) setState(() => _isStill = true);
    } finally {
      _isUpdating = false;
    }
  }

  /// Starts to decode from the first frame, in the repetition that is shown at [time].
  Future<void> _restart(Duration time) async {
    _disposeNext();
    _codec?.dispose();
    _codec = null;
    final descriptor = await ui.ImageDescriptor.encoded(_buffer!);
    final codec = await descriptor.instantiateCodec();
    final isAnimated = codec.frameCount > 1;
    descriptor.dispose();
    if (!mounted || !isAnimated) codec.dispose();
    if (!mounted) return;
    // Possible if the file is damaged. The codec of a single frame can't be used without the descriptor.
    if (!isAnimated) throw const FormatException('Only one frame can be decoded');
    _codec = codec;
    _shownAt = _nextAt = _duration * (time.inMicroseconds ~/ _duration.inMicroseconds);
  }

  void _disposeNext() {
    _next?.image.dispose();
    _next = null;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _disposeNext();
    _shown?.dispose();
    _codec?.dispose();
    _buffer?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isStill) return Image.file(File(widget.path));
    return AspectRatio(aspectRatio: 1, child: RawImage(image: _shown, fit: BoxFit.contain));
  }
}

/// Covers a sticker with the countdown until the recording starts.
class StickerCountdown extends StatelessWidget {
  const StickerCountdown(this.playback, {super.key});

  final StickerPlayback playback;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ValueListenableBuilder(
        valueListenable: playback.countdown,
        builder: (context, count, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          color: count == null ? Colors.transparent : Colors.black45,
          alignment: Alignment.center,
          child: count == null
              ? null
              : TweenAnimationBuilder(
                  key: ValueKey(count),
                  tween: Tween(begin: 1.4, end: 1.0),
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOut,
                  builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
                  child: Text(
                    "$count",
                    style: Theme.of(context).textTheme.displayLarge?.copyWith(
                      fontSize: 96,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
