import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/sound/sound_player.dart';
import 'package:stickers/src/sound/sound_service.dart';
import 'package:stickers/src/sound/sticker_playback.dart';
import 'package:stickers/src/widgets/sound_trimmer.dart';
import 'package:stickers/src/widgets/sticker_sound.dart';
import 'package:stickers/src/widgets/waveform.dart';
import 'package:whatsapp_stickers_plus/whatsapp_stickers.dart';

enum _Step {
  /// Shows the sound, or the ways to add one.
  idle,

  /// Lets the user choose a part of a file.
  trimming,

  countdown,
  recording,
  encoding,
}

/// Plays, records, adds and removes the sound of a sticker, next to which it's shown.
class SoundPanel extends StatefulWidget {
  const SoundPanel({
    super.key,
    required this.playback,
    required this.sound,
    required this.onChanged,
    this.isEnabled = true,
  });

  final StickerPlayback playback;

  /// The path of the current sound.
  final String? sound;

  /// Called with the new sound, a file in the media cache that WhatsApp accepts, or with null to remove it.
  final Future<void> Function(String? path) onChanged;

  final bool isEnabled;

  @override
  State<SoundPanel> createState() => SoundPanelState();
}

class SoundPanelState extends State<SoundPanel> {
  /// Longer than a sound, so that the best part can be chosen afterwards.
  static const _maxFreeDuration = Duration(seconds: 30);

  /// How long each number of the countdown is shown.
  static const _countdownInterval = Duration(milliseconds: 600);

  var _step = _Step.idle;
  bool _needsUpdate = false;

  SoundRecording? _recording;

  /// The file being trimmed. Completes with the sound made from it, or null if it was cancelled.
  ({String path, Duration duration, Completer<String?> sound})? _trimmed;

  /// When the sound must start, by the clock of [StickerPlayback.now].
  Duration _startedAt = Duration.zero;
  final _levels = <double>[];
  Timer? _limit;
  late final AppLifecycleListener _lifecycle;

  StickerPlayback get _playback => widget.playback;

  /// The animation plays while recording. Other stickers have nothing to be in sync with.
  bool get _isInSync => _playback.animationDuration > Duration.zero;

  Duration get _maxDuration => _isInSync ? maxSoundDuration : _maxFreeDuration;

  @override
  void initState() {
    super.initState();
    // Android only lets apps on screen record.
    _lifecycle = AppLifecycleListener(
      onHide: () {
        if (_step == _Step.countdown) _cancel();
        if (_step == _Step.recording) _finish();
      },
    );
    WhatsappStickers.supportsSounds().then((isSupported) {
      if (mounted && !isSupported) setState(() => _needsUpdate = true);
    }, onError: (e) => debugPrint("Couldn't get the version of WhatsApp: $e"));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _limit?.cancel();
    _recording?.cancel();
    _finishTrimming(null);
    super.dispose();
  }

  /// Stops adding a sound, if that is being done and can still be stopped. Returns whether it was.
  bool cancel() {
    switch (_step) {
      case _Step.trimming:
        _finishTrimming(null);
      case _Step.countdown || _Step.recording:
        _cancel();
      case _Step.idle || _Step.encoding:
        return false;
    }
    return true;
  }

  void _setStep(_Step step) {
    setState(() => _step = step);
    _playback.isRecording.value = step.index >= _Step.countdown.index;
  }

  Future<void> _showError(String message) => showDialog(
    context: context,
    builder: (context) => ErrorDialog(title: AppLocalizations.of(context)!.couldntLoadSound, message: message),
  );

  Future<void> _pickFile() async {
    _playback.stop();
    final String? path;
    try {
      path = await SoundService.pickFile();
    } on PlatformException catch (e) {
      if (mounted) await _showError(e.message ?? e.code);
      return;
    }
    if (path != null) await _trim(path);
  }

  /// Lets the user choose a part of the file at [path], which is deleted.
  Future<void> _trim(String path) async {
    try {
      final duration = await SoundService.duration(path);
      if (!mounted) return;
      if (duration == null) return await _showError(AppLocalizations.of(context)!.noSoundInFile);
      final trimmed = _trimmed = (path: path, duration: duration, sound: Completer());
      SoundTrimmer.start(_playback, path, duration);
      _setStep(_Step.trimming);
      final sound = await trimmed.sound.future;
      if (!mounted) return;
      _trimmed = null;
      _setStep(_Step.idle);
      if (sound == null) {
        await _playback.setSound(widget.sound);
      } else {
        await widget.onChanged(sound);
      }
    } finally {
      await _delete(path);
    }
  }

  void _finishTrimming(String? sound) {
    final completer = _trimmed?.sound;
    if (completer != null && !completer.isCompleted) completer.complete(sound);
  }

  static Future<void> _delete(String path) async {
    try {
      await File(path).delete();
    } catch (_) {}
  }

  Future<void> _record() async {
    final isAllowed = await SoundService.requestMicrophone();
    if (!mounted) return;
    if (!isAllowed) return _showError(AppLocalizations.of(context)!.microphoneDenied);
    StickerSounds.stop();
    _levels.clear();
    // Shows the first frame during the countdown.
    _isInSync ? _playback.seek(Duration.zero) : _playback.stop();
    _setStep(_Step.countdown);
    final recording = _recording = SoundRecording.start(
      onLevel: _onLevel,
      onError: (e) {
        if (!mounted || _recording?.hasFailed != true) return;
        _cancel();
        _showError(e.toString());
      },
    );
    for (var count = settings.recordingCountdown.value; count > 0; count--) {
      _playback.countdown.value = count;
      await Future.delayed(_countdownInterval);
      if (!mounted || recording != _recording) return;
    }
    await recording.started;
    // What was recorded too early must be there as well.
    if (settings.recordingLatency.value < 0) {
      await Future.delayed(Duration(milliseconds: -settings.recordingLatency.value));
    }
    if (!mounted || recording != _recording) return;
    _playback.countdown.value = null;
    final started = _isInSync ? await _playback.startRecording() : StickerPlayback.now;
    if (!mounted || recording != _recording) return;
    _startedAt = started;
    _limit = Timer(_maxDuration - (StickerPlayback.now - started), _finish);
    _setStep(_Step.recording);
  }

  void _onLevel(double level) {
    if (_step == _Step.recording) setState(() => _levels.add(level));
  }

  void _cancel() {
    _limit?.cancel();
    _recording?.cancel();
    _recording = null;
    _playback.countdown.value = null;
    _playback.stop();
    _setStep(_Step.idle);
  }

  Future<void> _finish() async {
    final recording = _recording;
    if (_step != _Step.recording || recording == null) return;
    _limit?.cancel();
    final isInSync = _isInSync;
    final length = StickerPlayback.now - _startedAt;
    final latency = Duration(milliseconds: settings.recordingLatency.value);
    _setStep(_Step.encoding);
    _playback.stop();
    String? path;
    try {
      // What was recorded late is still missing.
      if (isInSync && latency > Duration.zero) await Future.delayed(latency);
      final firstSampleAt = await recording.stop();
      path = recording.path;
      if (!isInSync) {
        if (!mounted) return;
        _recording = null;
        _setStep(_Step.idle);
        final trimmed = path;
        path = null;
        return await _trim(trimmed);
      }
      var start = _startedAt - firstSampleAt + latency;
      if (start < Duration.zero) start = Duration.zero;
      final sound = await SoundService.encode(path, start: start, end: start + length);
      if (mounted) await widget.onChanged(sound);
    } catch (e) {
      debugPrint("Couldn't record: $e");
      if (mounted) _showError(e is PlatformException ? e.message ?? e.code : e.toString());
    } finally {
      if (path != null) _delete(path);
      if (mounted && _recording == recording) {
        _recording = null;
        _setStep(_Step.idle);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final child = switch (_step) {
      _Step.idle when widget.sound != null => _PlayBar(
        playback: _playback,
        onRemove: widget.isEnabled ? () => widget.onChanged(null) : null,
      ),
      _Step.idle => _buildSources(l10n),
      _Step.trimming => SoundTrimmer(
        key: ValueKey(_trimmed!.path),
        playback: _playback,
        path: _trimmed!.path,
        duration: _trimmed!.duration,
        onFinished: _finishTrimming,
      ),
      _ => _buildRecorder(l10n, theme),
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.ease,
          alignment: Alignment.topCenter,
          child: child,
        ),
        if (_needsUpdate && widget.sound != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              l10n.soundNeedsUpdate,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
      ],
    );
  }

  Widget _buildSources(AppLocalizations l10n) {
    final style = OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12));
    Widget label(String text) => Text(text, maxLines: 1, overflow: TextOverflow.ellipsis);
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            style: style,
            onPressed: widget.isEnabled ? _pickFile : null,
            icon: const Icon(Icons.music_note),
            label: label(l10n.addSound),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: OutlinedButton.icon(
            style: style,
            onPressed: widget.isEnabled ? _record : null,
            icon: const Icon(Icons.mic),
            label: label(l10n.recordSound),
          ),
        ),
      ],
    );
  }

  Widget _buildRecorder(AppLocalizations l10n, ThemeData theme) {
    final colors = theme.colorScheme;
    final isRecording = _step == _Step.recording;
    final elapsed = isRecording ? StickerPlayback.now - _startedAt : Duration.zero;
    final animation = _playback.animationDuration;
    return Container(
      decoration: BoxDecoration(color: colors.surfaceContainerHighest, borderRadius: BorderRadius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Where the animation is, to stop at its end.
          SizedBox(
            height: 4,
            child: LinearProgressIndicator(
              value: _step == _Step.encoding
                  ? null
                  : isRecording && _isInSync
                  ? elapsed.inMicroseconds % animation.inMicroseconds / animation.inMicroseconds
                  : elapsed.inMicroseconds / _maxDuration.inMicroseconds,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 12, 8),
            child: Row(
              children: [
                IconButton(
                  tooltip: l10n.cancel,
                  onPressed: _step == _Step.encoding ? null : _cancel,
                  icon: const Icon(Icons.close),
                ),
                Expanded(
                  child: SizedBox(
                    height: 40,
                    child: CustomPaint(painter: _LevelsPainter(_levels, _levels.length, colors.primary)),
                  ),
                ),
                SizedBox(
                  width: 56,
                  child: Text(
                    formatSeconds(elapsed),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelLarge?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ),
                IconButton.filled(
                  tooltip: l10n.stopRecording,
                  style: IconButton.styleFrom(backgroundColor: colors.error, foregroundColor: colors.onError),
                  iconSize: 28,
                  onPressed: isRecording ? _finish : null,
                  icon: const Icon(Icons.stop),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Plays a sticker with its sound. Its width is the duration of the longest of both.
class _PlayBar extends StatelessWidget {
  const _PlayBar({required this.playback, required this.onRemove});

  final StickerPlayback playback;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(color: colors.secondaryContainer, borderRadius: BorderRadius.circular(24)),
      height: 48,
      child: ListenableBuilder(
        listenable: playback,
        builder: (context, _) => Row(
          children: [
            IconButton(
              tooltip: playback.isPlaying ? l10n.pauseSound : l10n.playSound,
              color: colors.onSecondaryContainer,
              icon: Icon(playback.isPlaying ? Icons.pause : Icons.play_arrow),
              onPressed: playback.hasSound ? () => playback.isPlaying ? playback.pause() : playback.play() : null,
            ),
            Expanded(child: _SeekBar(playback: playback, color: colors.onSecondaryContainer)),
            SizedBox(
              width: 44,
              child: Text(
                formatSeconds(playback.position > Duration.zero ? playback.position : playback.duration),
                textAlign: TextAlign.end,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: colors.onSecondaryContainer,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            IconButton(
              tooltip: l10n.removeSound,
              color: colors.onSecondaryContainer,
              icon: const Icon(Icons.close),
              onPressed: onRemove,
            ),
          ],
        ),
      ),
    );
  }
}

class _SeekBar extends StatefulWidget {
  const _SeekBar({required this.playback, required this.color});

  final StickerPlayback playback;
  final Color color;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  /// Whether it was playing before being dragged.
  bool _wasPlaying = false;

  @override
  Widget build(BuildContext context) {
    final playback = widget.playback;
    return LayoutBuilder(
      builder: (context, constraints) {
        Duration timeAt(Offset position) =>
            playback.duration * (position.dx / constraints.maxWidth).clamp(0.0, 1.0);

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) => playback.play(from: timeAt(details.localPosition)),
          onHorizontalDragStart: (details) {
            _wasPlaying = playback.isPlaying;
            playback.seek(timeAt(details.localPosition));
          },
          onHorizontalDragUpdate: (details) => playback.seek(timeAt(details.localPosition)),
          onHorizontalDragEnd: (_) {
            if (_wasPlaying) playback.play();
          },
          child: CustomPaint(
            size: const Size(double.infinity, 48),
            painter: _SeekBarPainter(
              playback.waveform,
              sound: playback.soundDuration,
              animation: playback.animationDuration,
              position: playback.position,
              color: widget.color,
            ),
          ),
        );
      },
    );
  }
}

class _SeekBarPainter extends CustomPainter {
  const _SeekBarPainter(
    this.waveform, {
    required this.sound,
    required this.animation,
    required this.position,
    required this.color,
  });

  final SoundWaveform waveform;
  final Duration sound;
  final Duration animation;
  final Duration position;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (sound == Duration.zero) return;
    final total = math.max(sound.inMicroseconds, animation.inMicroseconds);
    double xOf(Duration time) => size.width * time.inMicroseconds / total;
    final faded = color.withValues(alpha: .4);

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final soundWidth = xOf(sound);
    paintWaveform(
      canvas,
      Rect.fromLTWH(0, 10, soundWidth, size.height - 20),
      waveform,
      start: 0,
      end: SoundWaveform.levelsIn(sound),
      color: color,
      upcomingColor: faded,
      progress: position == Duration.zero ? 1 : xOf(position) / soundWidth,
    );
    final line = Paint()
      ..color = faded
      ..strokeWidth = 1.5;
    // The animation goes on without sound.
    if (soundWidth < size.width) {
      canvas.drawLine(Offset(soundWidth, size.height / 2), Offset(size.width, size.height / 2), line);
    }
    // The animation starts again.
    if (animation > Duration.zero) {
      for (var end = animation; end.inMicroseconds < total; end += animation) {
        final x = xOf(end);
        canvas.drawLine(Offset(x, 5), Offset(x, size.height - 5), line);
      }
    }
    canvas.restore();

    if (position > Duration.zero) {
      final x = xOf(position).clamp(1.0, size.width - 1);
      canvas.drawLine(
        Offset(x, 8),
        Offset(x, size.height - 8),
        Paint()
          ..color = color
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(_SeekBarPainter oldDelegate) =>
      oldDelegate.waveform != waveform ||
      oldDelegate.sound != sound ||
      oldDelegate.animation != animation ||
      oldDelegate.position != position ||
      oldDelegate.color != color;
}

/// Draws the last levels, with the newest one on the right.
class _LevelsPainter extends CustomPainter {
  const _LevelsPainter(this.levels, this.count, this.color);

  final List<double> levels;

  /// The list is always the same, so it can't be compared.
  final int count;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const spacing = 6.0;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i * spacing < size.width; i++) {
      final x = size.width - (i + .5) * spacing;
      // Voices are much quieter than the maximum.
      final level = i < count ? math.sqrt(levels[count - 1 - i]) : 0.0;
      final height = level * (size.height - 4) / 2;
      canvas.drawLine(Offset(x, size.height / 2 - height), Offset(x, size.height / 2 + height), paint);
    }
  }

  @override
  bool shouldRepaint(_LevelsPainter oldDelegate) => oldDelegate.count != count || oldDelegate.color != color;
}
