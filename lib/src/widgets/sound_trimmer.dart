import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/sound/sound_service.dart';
import 'package:stickers/src/sound/sticker_playback.dart';
import 'package:stickers/src/video/trim_limit.dart';
import 'package:stickers/src/widgets/sticker_sound.dart';
import 'package:stickers/src/widgets/video_trim_bar.dart';
import 'package:stickers/src/widgets/waveform.dart';

/// Lets the user choose a part of the sound of a file, while [playback] plays it in a loop together with the sticker.
///
/// Call [start] before showing it.
class SoundTrimmer extends StatefulWidget {
  const SoundTrimmer({
    super.key,
    required this.playback,
    required this.path,
    required this.duration,
    required this.onFinished,
  });

  final StickerPlayback playback;
  final String path;

  /// How long the whole sound is.
  final Duration duration;

  /// Called with the path of a sound that WhatsApp accepts, or with null if the user cancels.
  final void Function(String? sound) onFinished;

  /// Starts to play the part that is selected at first.
  static void start(StickerPlayback playback, String path, Duration duration) =>
      playback.startTrimming(path, Duration.zero, duration < maxStickerDuration ? duration : maxStickerDuration);

  @override
  State<SoundTrimmer> createState() => _SoundTrimmerState();
}

class _SoundTrimmerState extends State<SoundTrimmer> with SingleTickerProviderStateMixin {
  /// The trim bar shows this much at most, as it would be impossible to select a few seconds of a long sound otherwise.
  static const _maxVisible = Duration(seconds: 20);
  static const _minDuration = Duration(milliseconds: 200);

  late final Duration _visible = widget.duration < _maxVisible ? widget.duration : _maxVisible;

  /// Where the visible part starts.
  Duration _offset = Duration.zero;

  /// The selected part of the visible one.
  late RangeValues _range = RangeValues(0, maxTrimSpan(_visible, 1));

  late final _scroll = AnimationController(vsync: this, duration: const Duration(milliseconds: 300));
  bool _isDragging = false;

  /// Whether the playhead is what is being dragged.
  bool _isSeeking = false;
  bool _isEncoding = false;
  Timer? _revealTimer;

  StickerPlayback get _playback => widget.playback;

  bool get _isLong => widget.duration > _maxVisible;

  Duration get _start => _offset + _visible * _range.start;

  Duration get _end => _offset + _visible * _range.end;

  @override
  void initState() {
    super.initState();
    // This is larger than what was there before, so it may not fit on small screens.
    _revealTimer = Timer(const Duration(milliseconds: 300), () {
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 200),
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  @override
  void dispose() {
    _revealTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// Shows the sticker as it is when the selected part starts.
  void _showStart() {
    _playback.setTrimRange(_start, _end);
    _playback.seek(Duration.zero);
  }

  void _play() => _playback.play(from: Duration.zero);

  /// Shows the part around [center], and moves the selection along with it.
  void _moveTo(Duration center) {
    setState(() => _offset = _limitOffset(center - _visible ~/ 2));
    _showStart();
  }

  Duration _limitOffset(Duration offset) {
    final max = widget.duration - _visible;
    return offset < Duration.zero ? Duration.zero : (offset > max ? max : offset);
  }

  /// Scrolls when the selection touches a side of the visible part, so that it can be moved further.
  void _scrollToSelection() {
    final isAtStart = _range.start < .02 && _offset > Duration.zero;
    final isAtEnd = _range.end > .98 && _offset + _visible < widget.duration;
    if (!_isLong || !(isAtStart || isAtEnd)) return;
    final start = _start;
    final end = _end;
    final from = _offset;
    final to = _limitOffset((start + end) ~/ 2 - _visible ~/ 2);

    final curve = CurvedAnimation(parent: _scroll, curve: Curves.easeInOut);
    void update() {
      setState(() {
        _offset = from + (to - from) * curve.value;
        // What is selected stays the same.
        _range = RangeValues(_fractionOf(start), _fractionOf(end));
      });
    }

    _scroll.reset();
    curve.addListener(update);
    _scroll.forward().whenCompleteOrCancel(() => curve.dispose());
  }

  double _fractionOf(Duration time) =>
      ((time - _offset).inMicroseconds / _visible.inMicroseconds).clamp(0.0, 1.0).toDouble();

  Future<void> _done() async {
    _playback.pause();
    setState(() => _isEncoding = true);
    try {
      final sound = await SoundService.encode(widget.path, start: _start, end: _end);
      if (mounted) widget.onFinished(sound);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isEncoding = false);
      showDialog(
        context: context,
        builder: (context) => ErrorDialog(title: AppLocalizations.of(context)!.couldntLoadSound, message: e.toString()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(color: colors.secondaryContainer, borderRadius: BorderRadius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: 4, child: _isEncoding ? const LinearProgressIndicator() : null),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
            child: ListenableBuilder(listenable: _playback, builder: (context, _) => _buildControls()),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: IgnorePointer(
              ignoring: _isEncoding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListenableBuilder(listenable: _playback, builder: (context, _) => _buildTrimBar()),
                  if (_isLong) ...[
                    const SizedBox(height: 8),
                    ListenableBuilder(listenable: _playback, builder: (context, _) => _buildOverview(colors)),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildControls() {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSecondaryContainer;
    const figures = [FontFeature.tabularFigures()];
    return Row(
      children: [
        IconButton(
          tooltip: l10n.cancel,
          color: color,
          onPressed: _isEncoding ? null : () => widget.onFinished(null),
          icon: const Icon(Icons.close),
        ),
        IconButton(
          tooltip: _playback.isPlaying ? l10n.pauseSound : l10n.playSound,
          color: color,
          onPressed: _isEncoding || !_playback.hasSound
              ? null
              : () => _playback.isPlaying ? _playback.pause() : _playback.play(),
          icon: Icon(_playback.isPlaying ? Icons.pause : Icons.play_arrow),
        ),
        Expanded(
          child: Column(
            children: [
              Text(
                formatSeconds(_end - _start),
                style: theme.textTheme.labelLarge?.copyWith(color: color, fontFeatures: figures),
              ),
              Text(
                "${_formatTime(_start)} – ${_formatTime(_end)}",
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(color: color, fontFeatures: figures),
              ),
            ],
          ),
        ),
        // As wide as the pause button, so that the times are in the center.
        const SizedBox(width: 48),
        IconButton.filled(
          tooltip: l10n.done,
          onPressed: _isEncoding ? null : _done,
          icon: const Icon(Icons.check),
        ),
      ],
    );
  }

  Widget _buildTrimBar() {
    final start = SoundWaveform.levelsIn(_offset);
    return VideoTrimBar(
      height: 56,
      range: _range,
      minRangeDistance: math.min(.5, _minDuration.inMicroseconds / _visible.inMicroseconds),
      waveform: (waveform: _playback.waveform, start: start, end: start + SoundWaveform.levelsIn(_visible)),
      // Stays at the end while the animation goes on without sound.
      playbackPosition: _fractionOf(_start + _playback.position).clamp(_range.start, _range.end),
      onChangeStart: (_) {
        _isDragging = true;
        _scroll.stop();
        _playback.pause();
      },
      onChanged: (values) {
        // The handle that isn't dragged follows once the range is too long.
        setState(() => _range = limitTrimRange(values, maxTrimSpan(_visible, 1), keepEnd: values.start == _range.start));
        _showStart();
      },
      onChangeEnd: (_) {
        // Also called after a tap.
        if (!_isDragging) return;
        _isDragging = false;
        if (_isSeeking) {
          _isSeeking = false;
          _playback.play();
        } else {
          _play();
          _scrollToSelection();
        }
      },
      onSeek: (position) {
        final target = _offset + _visible * position - _start;
        if (_isDragging) {
          _isSeeking = true;
          _playback.seek(target);
        } else {
          _playback.play(from: target);
        }
      },
    );
  }

  /// The whole sound, to choose the part shown by the trim bar.
  Widget _buildOverview(ColorScheme colors) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        void moveTo(Offset position) => _moveTo(widget.duration * (position.dx / width).clamp(0.0, 1.0));

        // At least wide enough to be seen.
        final frameWidth = math.max(8.0, width * _visible.inMicroseconds / widget.duration.inMicroseconds);
        final scrolled = _offset.inMicroseconds / (widget.duration - _visible).inMicroseconds;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) {
            _scroll.stop();
            moveTo(details.localPosition);
            _play();
          },
          onHorizontalDragStart: (details) {
            _scroll.stop();
            moveTo(details.localPosition);
          },
          onHorizontalDragUpdate: (details) => moveTo(details.localPosition),
          onHorizontalDragEnd: (_) => _play(),
          child: SizedBox(
            height: 36,
            child: Stack(
              children: [
                Positioned.fill(
                  top: 4,
                  bottom: 4,
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: WaveformPainter(
                        _playback.waveform,
                        duration: widget.duration,
                        color: colors.onSecondaryContainer,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: (width - frameWidth) * scrolled,
                  top: 0,
                  bottom: 0,
                  width: frameWidth,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: .2),
                      border: Border.all(color: colors.primary, width: 2),
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

String _formatTime(Duration time) {
  final seconds = (time.inMilliseconds % 60000 / 1000).toStringAsFixed(1).padLeft(4, '0');
  return "${time.inMinutes}:$seconds";
}
