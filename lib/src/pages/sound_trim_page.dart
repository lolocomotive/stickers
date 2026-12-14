import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/pages/default_page.dart';
import 'package:stickers/src/sound/sound_player.dart';
import 'package:stickers/src/sound/sound_service.dart';
import 'package:stickers/src/video/trim_limit.dart';
import 'package:stickers/src/widgets/progress_bar_button.dart';
import 'package:stickers/src/widgets/sticker_sound.dart';
import 'package:stickers/src/widgets/video_trim_bar.dart';
import 'package:stickers/src/widgets/waveform.dart';

/// Lets the user choose a part of the sound of a file, which is played in a loop.
///
/// Returns the path of a sound that WhatsApp accepts.
class SoundTrimPage extends StatefulWidget {
  const SoundTrimPage({super.key, required this.path, required this.duration});

  final String path;
  final Duration duration;

  @override
  State<SoundTrimPage> createState() => _SoundTrimPageState();
}

class _SoundTrimPageState extends State<SoundTrimPage> with SingleTickerProviderStateMixin {
  /// The trim bar shows this much at most, as it would be impossible to select a few seconds of a long sound otherwise.
  static const _maxVisible = Duration(seconds: 20);
  static const _minDuration = Duration(milliseconds: 200);

  late final SoundPlayer _player;
  SoundWaveform _waveform = SoundWaveform.empty;
  StreamSubscription<SoundWaveform>? _subscription;

  late final Duration _visible = widget.duration < _maxVisible ? widget.duration : _maxVisible;

  /// Where the visible part starts.
  Duration _offset = Duration.zero;

  /// The selected part of the visible one.
  late RangeValues _range = RangeValues(0, maxTrimSpan(_visible, 1));

  late final _scroll = AnimationController(vsync: this, duration: const Duration(milliseconds: 300));
  bool _isDragging = false;

  /// Where the playhead is being dragged to.
  Duration? _seekTarget;
  bool _isEncoding = false;

  bool get _isLong => widget.duration > _maxVisible;

  Duration get _start => _offset + _visible * _range.start;

  Duration get _end => _offset + _visible * _range.end;

  @override
  void initState() {
    super.initState();
    StickerSounds.stop();
    _player = SoundPlayer(widget.path, end: _end, loop: true)..play();
    _subscription = SoundService.waveform(widget.path).listen(
      (waveform) => setState(() => _waveform = waveform),
      onError: (e) => debugPrint("Couldn't load waveform: $e"),
    );
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _scroll.dispose();
    _player.dispose();
    super.dispose();
  }

  void _playSelection({Duration? from}) {
    _player.setRange(_start, _end);
    _player.play(from: from);
  }

  /// Shows the part around [center], and moves the selection along with it.
  void _moveTo(Duration center) {
    final max = widget.duration - _visible;
    final offset = center - _visible ~/ 2;
    setState(() => _offset = offset < Duration.zero ? Duration.zero : (offset > max ? max : offset));
  }

  /// Scrolls when the selection touches a side of the visible part, so that it can be moved further.
  void _scrollToSelection() {
    final isAtStart = _range.start < .02 && _offset > Duration.zero;
    final isAtEnd = _range.end > .98 && _offset + _visible < widget.duration;
    if (!_isLong || !(isAtStart || isAtEnd)) return;
    final start = _start;
    final end = _end;
    final from = _offset;
    final centered = (start + end) ~/ 2 - _visible ~/ 2;
    final max = widget.duration - _visible;
    final to = centered < Duration.zero ? Duration.zero : (centered > max ? max : centered);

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
    _player.pause();
    setState(() => _isEncoding = true);
    try {
      final sound = await SoundService.encode(widget.path, start: _start, end: _end);
      if (mounted) Navigator.of(context).pop(sound);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isEncoding = false);
      showDialog(
        context: context,
        builder: (context) =>
            ErrorDialog(title: AppLocalizations.of(context)!.couldntLoadSound, message: e.toString()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final timeStyle = theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant);
    return DefaultActivity(
      appBar: AppBar(title: Text(l10n.trimSound)),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Center(
                  child: FittedBox(
                    child: ListenableBuilder(
                      listenable: _player,
                      builder: (context, _) => IconButton.filled(
                        tooltip: _player.isPlaying ? l10n.stopSound : l10n.playSound,
                        padding: const EdgeInsets.all(28),
                        iconSize: 56,
                        onPressed: _isEncoding ? null : () => _player.isPlaying ? _player.pause() : _playSelection(),
                        icon: Icon(_player.isPlaying ? Icons.pause : Icons.play_arrow),
                      ),
                    ),
                  ),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(_formatTime(_start), style: timeStyle),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      formatSeconds(_end - _start),
                      style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.bold, color: colors.primary),
                    ),
                  ),
                  Text(_formatTime(_end), style: timeStyle),
                ],
              ),
              const SizedBox(height: 4),
              IgnorePointer(
                ignoring: _isEncoding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ListenableBuilder(listenable: _player, builder: (context, _) => _buildTrimBar()),
                    if (_isLong) ...[const SizedBox(height: 12), _buildOverview(colors)],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              ProgressBarButton(
                onPressed: _isEncoding ? null : _done,
                showProgress: _isEncoding,
                child: Text(l10n.done),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTrimBar() {
    final start = SoundWaveform.levelsIn(_offset);
    return VideoTrimBar(
      height: 88,
      range: _range,
      minRangeDistance: math.min(.5, _minDuration.inMicroseconds / _visible.inMicroseconds),
      waveform: (waveform: _waveform, start: start, end: start + SoundWaveform.levelsIn(_visible)),
      playbackPosition: _fractionOf(_seekTarget ?? _player.position).clamp(_range.start, _range.end),
      onChangeStart: (_) {
        _isDragging = true;
        _scroll.stop();
        _player.pause();
      },
      onChanged: (values) => setState(() {
        // The handle that isn't dragged follows once the range is too long.
        _range = limitTrimRange(values, maxTrimSpan(_visible, 1), keepEnd: values.start == _range.start);
      }),
      onChangeEnd: (_) {
        // Also called after a tap.
        if (!_isDragging) return;
        _isDragging = false;
        final target = _seekTarget;
        _seekTarget = null;
        _playSelection(from: target);
        if (target == null) _scrollToSelection();
      },
      onSeek: (position) {
        final target = _offset + _visible * position;
        if (_isDragging) {
          setState(() => _seekTarget = target);
        } else {
          _playSelection(from: target);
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
            _playSelection();
          },
          onHorizontalDragStart: (details) {
            _scroll.stop();
            _player.pause();
            moveTo(details.localPosition);
          },
          onHorizontalDragUpdate: (details) => moveTo(details.localPosition),
          onHorizontalDragEnd: (_) => _playSelection(),
          child: SizedBox(
            height: 40,
            child: Stack(
              children: [
                Positioned.fill(
                  top: 4,
                  bottom: 4,
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: WaveformPainter(_waveform, duration: widget.duration, color: colors.onSurfaceVariant),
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
