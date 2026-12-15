import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:video_player/video_player.dart';

/// Plays a part of the sound of an audio or video file. Notifies its listeners on every frame while it plays.
class SoundPlayer extends ChangeNotifier {
  SoundPlayer(String path, {required Duration end, this.onFinished})
    : _end = end,
      _controller = VideoPlayerController.file(File(path)) {
    _initialized = _controller.initialize();
    // Errors are handled where it's awaited.
    _initialized.ignore();
    _controller.addListener(_onValue);
  }

  final VideoPlayerController _controller;
  late final Future<void> _initialized;

  /// Called when the end is reached, or when the file can't be played.
  final VoidCallback? onFinished;

  Duration _start = Duration.zero;
  Duration _end;

  bool _isPlaying = false;
  bool _isSeeking = false;
  bool _isDisposed = false;

  /// Incremented by each call, so that earlier ones still waiting know that they're outdated.
  int _call = 0;

  /// The player only tells its position from time to time, so the time since then is added to it.
  Duration _knownPosition = Duration.zero;
  final _sinceKnown = Stopwatch();

  late final _ticker = Ticker((_) => _onTick());

  bool get isPlaying => _isPlaying;

  /// Whether the file can't be played.
  bool get hasFailed => _hasFailed;
  bool _hasFailed = false;

  Duration get position {
    final position = _knownPosition + _sinceKnown.elapsed;
    return position > _end ? _end : position;
  }

  /// Asks the player instead of estimating it, so it's still zero until the sound can be heard.
  Future<Duration?> get exactPosition => _controller.position;

  /// Sets the part to play, without changing the position.
  void setRange(Duration start, Duration end) {
    _start = start;
    _end = end;
  }

  /// Plays from [from], or from the start of the range.
  Future<void> play({Duration? from}) async {
    final call = ++_call;
    final target = from ?? _start;
    _isPlaying = true;
    _isSeeking = true;
    _setKnownPosition(target, isMoving: false);
    if (!_ticker.isActive) _ticker.start();
    notifyListeners();
    try {
      await _initialized;
      if (call != _call) return;
      await _controller.seekTo(target);
      if (call != _call) return;
      await _controller.play();
    } catch (e) {
      debugPrint("Couldn't play sound: $e");
      _hasFailed = true;
      if (call == _call) _finish();
      return;
    }
    if (call == _call) _isSeeking = false;
  }

  void pause() {
    _call++;
    final stoppedAt = position;
    _isPlaying = false;
    _isSeeking = false;
    _setKnownPosition(stoppedAt, isMoving: false);
    _ticker.stop();
    if (_controller.value.isInitialized) _controller.pause();
    notifyListeners();
  }

  void _setKnownPosition(Duration position, {required bool isMoving}) {
    _knownPosition = position;
    _sinceKnown.reset();
    isMoving ? _sinceKnown.start() : _sinceKnown.stop();
  }

  void _onValue() {
    if (!_isPlaying || _isSeeking) return;
    final value = _controller.value;
    if (value.hasError) _hasFailed = true;
    if (value.hasError || value.isCompleted) {
      _finish();
    } else if (value.position != _knownPosition || value.isPlaying != _sinceKnown.isRunning) {
      // Also when the app goes to the background and comes back, which pauses the player.
      _setKnownPosition(value.position, isMoving: value.isPlaying);
    }
  }

  void _onTick() {
    if (!_isSeeking && position >= _end) {
      _finish();
    } else {
      notifyListeners();
    }
  }

  void _finish() {
    pause();
    _setKnownPosition(_start, isMoving: false);
    onFinished?.call();
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _call++;
    _isDisposed = true;
    _ticker.dispose();
    _controller.removeListener(_onValue);
    _controller.dispose();
    super.dispose();
  }
}

/// Plays the sounds of stickers, one at a time.
abstract final class StickerSounds {
  static final _current = ValueNotifier<({String path, SoundPlayer player})?>(null);

  /// Notifies when another sound is played, or none anymore.
  static Listenable get changes => _current;

  /// The player of the sound at [path] while it is playing.
  static SoundPlayer? playerOf(String path) => _current.value?.path == path ? _current.value!.player : null;

  /// Plays the sound at [path], which lasts [duration] at most, or stops it.
  static void toggle(String path, {Duration duration = const Duration(seconds: 11)}) {
    final isPlaying = playerOf(path) != null;
    stop();
    if (isPlaying) return;
    final player = SoundPlayer(path, end: duration, onFinished: () => stop(path));
    _current.value = (path: path, player: player);
    player.play();
  }

  /// Stops what is playing, if it's the sound at [path] or if that is null.
  static void stop([String? path]) {
    final current = _current.value;
    if (current == null || (path != null && path != current.path)) return;
    _current.value = null;
    // It may be what called this.
    scheduleMicrotask(current.player.dispose);
  }
}
