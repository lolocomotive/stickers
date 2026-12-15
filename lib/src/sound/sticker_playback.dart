import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:stickers/src/sound/sound_player.dart';
import 'package:stickers/src/sound/sound_service.dart';
import 'package:video_player/video_player.dart';

enum _State {
  /// The animation plays in a loop, without sound.
  looping,

  /// The animation and the sound play together, once.
  playing,
  paused,

  /// The animation plays in a loop while a sound is recorded.
  recording,
}

/// Plays a sticker together with its sound, like WhatsApp does when it's tapped.
///
/// Neither has to be as long as the other: the animation starts again as long as there is sound.
///
/// Notifies its listeners on every frame while the sound plays. The animation is either a [video], or drawn by a
/// StickerView, which follows [animationTime].
class StickerPlayback extends ChangeNotifier {
  /// What is left of the countdown until the recording starts.
  final countdown = ValueNotifier<int?>(null);

  /// Whether a sound is being recorded, or about to be.
  final isRecording = ValueNotifier<bool>(false);

  /// Whether the user is choosing a part of a file as the new sound. See [startTrimming].
  ValueListenable<bool> get isTrimming => _isTrimming;
  final _isTrimming = ValueNotifier<bool>(false);

  VideoPlayerController? _video;
  Duration _animationDuration = Duration.zero;

  String? _soundPath;
  SoundPlayer? _sound;

  /// Where the sound starts in its file, which is only a part of it while trimming.
  Duration _soundStart = Duration.zero;
  Duration _soundDuration = Duration.zero;
  SoundWaveform _waveform = SoundWaveform.empty;
  StreamSubscription<SoundWaveform>? _waveformSubscription;

  _State _state = _State.looping;

  /// The time is [_base] and what elapsed on [_clock], or where the sound is while there is one.
  Duration _base = Duration.zero;
  final _clock = Stopwatch()..start();
  bool _followsSound = false;

  late final _ticker = Ticker((_) => _onTick());
  bool _isDisposed = false;

  /// Incremented by each call, so that earlier ones still waiting know that they're outdated.
  int _call = 0;

  /// Where the video must be moved to once it's done with the current one.
  Duration? _videoTarget;
  Future<void>? _seeking;

  /// Keeps the video in sync with the sound.
  Timer? _syncTimer;

  bool get isPlaying => _state == _State.playing;

  /// Whether there is a sound, and it can be played.
  bool get hasSound => _sound != null;

  SoundWaveform get waveform => _waveform;

  Duration get soundDuration => _soundDuration;

  /// Zero if the sticker isn't animated.
  Duration get animationDuration => _animationDuration;

  /// The duration of the longest of both.
  Duration get duration => _animationDuration > _soundDuration ? _animationDuration : _soundDuration;

  /// The time since the sticker and its sound started.
  Duration get position => _state == _State.looping ? Duration.zero : _time;

  /// The time since the animation started for the first time, so it's more than its duration once it's repeated.
  Duration get animationTime => _time;

  Duration get _time => _followsSound ? _sound!.position - _soundStart : _base + _clock.elapsed;

  void _setTime(Duration time, {required bool isMoving}) {
    _followsSound = false;
    _base = time;
    _clock.reset();
    isMoving ? _clock.start() : _clock.stop();
  }

  set animationDuration(Duration value) {
    if (value == _animationDuration) return;
    _animationDuration = value;
    notifyListeners();
  }

  /// Must be initialized. It belongs to the caller, who must dispose it after this.
  set video(VideoPlayerController video) {
    _video = video;
    animationDuration = video.value.duration;
    if (_state == _State.paused) {
      _seekVideo(_time);
    } else {
      video.play();
    }
  }

  /// Changes the sound, and plays it if [play] is set.
  Future<void> setSound(String? path, {bool play = false}) async {
    if (path == _soundPath) return;
    _removeSound();
    if (path == null) return;
    _soundPath = path;

    final duration = await SoundService.duration(path);
    if (_isDisposed || path != _soundPath || duration == null) return;
    _loadSound(path, Duration.zero, duration);
    if (play) this.play();
  }

  /// Plays the part of the file at [path] from [start] to [end] in a loop, in place of the sound, until that is set
  /// again with [setSound].
  void startTrimming(String path, Duration start, Duration end) {
    _removeSound();
    _soundPath = path;
    _isTrimming.value = true;
    _loadSound(path, start, end);
    play();
  }

  /// Changes the part of the file that is played. Must be called while paused.
  void setTrimRange(Duration start, Duration end) {
    _soundStart = start;
    _soundDuration = end - start;
    _sound?.setRange(start, end);
    notifyListeners();
  }

  void _removeSound() {
    stop();
    _isTrimming.value = false;
    _soundPath = null;
    _sound?.dispose();
    _sound = null;
    _soundStart = _soundDuration = Duration.zero;
    _waveform = SoundWaveform.empty;
    _waveformSubscription?.cancel();
    _waveformSubscription = null;
    notifyListeners();
  }

  void _loadSound(String path, Duration start, Duration end) {
    _soundStart = start;
    _soundDuration = end - start;
    _sound = SoundPlayer(path, end: end, onFinished: _onSoundFinished)..setRange(start, end);
    _waveformSubscription = SoundService.waveform(path).listen((waveform) {
      _waveform = waveform;
      notifyListeners();
    }, onError: (e) => debugPrint("Couldn't load waveform: $e"));
    notifyListeners();
  }

  /// Plays both from [from], from where they were paused, or from the start.
  Future<void> play({Duration? from}) async {
    final call = ++_call;
    var start = from ?? position;
    if (start >= duration) start = Duration.zero;
    StickerSounds.stop();
    _stopSyncing();
    _state = _State.playing;
    _setTime(start, isMoving: false);
    if (!_ticker.isActive) _ticker.start();
    notifyListeners();

    await _seekVideo(start);
    if (call != _call) return;
    final sound = _sound;
    if (sound != null && start < _soundDuration) {
      _followsSound = true;
      final target = _soundStart + start;
      await sound.play(from: target);
      // It takes a moment until it can be heard.
      for (var i = 0; i < 25 && call == _call; i++) {
        if ((await sound.exactPosition ?? target) > target) break;
        await Future.delayed(const Duration(milliseconds: 10));
      }
      if (call != _call) return;
      if (_video != null) _syncTimer = Timer.periodic(const Duration(milliseconds: 200), (_) => _syncVideo(sound));
    } else {
      _setTime(start, isMoving: true);
    }
    await _video?.play();
  }

  /// Makes the video a bit faster or slower until it's where the sound is, which can't be seen unlike a jump.
  Future<void> _syncVideo(SoundPlayer sound) async {
    final call = _call;
    final video = _video!;
    final askedAt = now;
    final position = await video.position;
    final soundPosition = await sound.exactPosition;
    if (call != _call || !_followsSound || position == null || soundPosition == null) return;
    if (now - askedAt > const Duration(milliseconds: 60)) return;
    final length = _animationDuration.inMicroseconds;
    if (length == 0) return;
    var behind = (soundPosition - _soundStart - position).inMicroseconds % length;
    // The video may be in the next or the previous repetition.
    if (behind > length / 2) behind -= length;
    final isInSync = behind.abs() < 25000;
    final speed = isInSync ? 1.0 : (1 + behind / 400000).clamp(.5, 2.0).toDouble();
    if (speed != video.value.playbackSpeed) await video.setPlaybackSpeed(speed);
  }

  void _stopSyncing() {
    _syncTimer?.cancel();
    _syncTimer = null;
    final video = _video;
    if (video != null && video.value.playbackSpeed != 1) video.setPlaybackSpeed(1);
  }

  void pause() => seek(position);

  /// Pauses at [target].
  void seek(Duration target) {
    _halt();
    _state = _State.paused;
    _setTime(target, isMoving: false);
    _seekVideo(target);
    notifyListeners();
  }

  /// Stops the sound, the animation continues.
  void stop() {
    if (_state == _State.looping) return;
    final time = _time;
    _halt();
    _state = _State.looping;
    _setTime(time, isMoving: true);
    _resumeVideo();
    notifyListeners();
  }

  /// Plays the video where it is, once it isn't being moved anymore, as that pauses it.
  Future<void> _resumeVideo() async {
    final call = _call;
    await _seeking;
    if (call == _call) await _video?.play();
  }

  /// Plays the animation from the start without sound, until [stop] is called.
  ///
  /// Returns when it started, by the clock of [now].
  Future<Duration> startRecording() async {
    _halt();
    final call = _call;
    _state = _State.recording;
    _setTime(Duration.zero, isMoving: true);
    var start = now;
    final video = _video;
    if (video != null) {
      await _seeking;
      await video.play();
      // It doesn't start right away, so it's measured.
      for (var i = 0; i < 10 && call == _call; i++) {
        await Future.delayed(const Duration(milliseconds: 40));
        final askedAt = now;
        final position = await video.position ?? Duration.zero;
        if (position == Duration.zero) continue;
        start = (askedAt + now) ~/ 2 - position;
        if (call == _call) _setTime(now - start, isMoving: true);
        break;
      }
    }
    return start;
  }

  static final _now = Stopwatch()..start();

  static Duration get now => _now.elapsed;

  void _halt() {
    _call++;
    _ticker.stop();
    _stopSyncing();
    _followsSound = false;
    if (_sound?.isPlaying ?? false) _sound!.pause();
    _video?.pause();
  }

  void _onSoundFinished() {
    if (_state != _State.playing || !_followsSound) return;
    _stopSyncing();
    _setTime(_soundDuration, isMoving: true);
  }

  void _onTick() {
    if (_time >= duration) {
      _isTrimming.value && !(_sound?.hasFailed ?? true) ? play(from: Duration.zero) : stop();
    } else {
      notifyListeners();
    }
  }

  /// Returns once the video is at [time], or at where it was asked to go since then.
  Future<void> _seekVideo(Duration time) async {
    final video = _video;
    if (video == null || _animationDuration == Duration.zero) return;
    _videoTarget = Duration(microseconds: time.inMicroseconds % _animationDuration.inMicroseconds);
    await (_seeking ??= _seekToTarget(video).whenComplete(() => _seeking = null));
  }

  Future<void> _seekToTarget(VideoPlayerController video) async {
    while (_videoTarget != null && !_isDisposed) {
      final target = _videoTarget!;
      _videoTarget = null;
      await video.pause();
      await video.seekTo(target);
    }
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _call++;
    _syncTimer?.cancel();
    _ticker.dispose();
    _waveformSubscription?.cancel();
    _sound?.dispose();
    countdown.dispose();
    isRecording.dispose();
    _isTrimming.dispose();
    super.dispose();
  }
}
