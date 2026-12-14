import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/sound/sticker_playback.dart';
import 'package:stickers/src/util.dart';
import 'package:whatsapp_stickers_plus/whatsapp_stickers.dart';

/// WhatsApp rejects packs with longer sounds.
const Duration maxSoundDuration = Duration(milliseconds: WhatsappStickerLimits.maxSoundDuration);

/// The native side is in SoundChannels.kt.
abstract final class SoundService {
  static const _methods = MethodChannel('de.loicezt.stickers/sound');
  static const _waveform = EventChannel('de.loicezt.stickers/waveform');
  static const _record = EventChannel('de.loicezt.stickers/record');

  /// The duration of the sound of an audio or video file, or null if it has none.
  static Future<Duration?> duration(String path) async {
    final microseconds = await _methods.invokeMethod<int>('duration', path);
    return microseconds == null ? null : Duration(microseconds: microseconds);
  }

  /// Converts a part of the sound of [input], sped up by [speed], to one WhatsApp accepts.
  ///
  /// Returns the path of the new file in the media cache.
  static Future<String> encode(String input, {required Duration start, required Duration end, double speed = 1}) async {
    final path = await _methods.invokeMethod<String>('encode', {
      'input': input,
      'outputBase': "$mediaCacheDir/sound_${uid()}",
      'startUs': start.inMicroseconds,
      'endUs': end.inMicroseconds,
      'speed': speed,
    });
    return path!;
  }

  /// The waveform of an audio or video file, which grows while the file is decoded.
  static Stream<SoundWaveform> waveform(String path) {
    var waveform = SoundWaveform.empty;
    return _waveform.receiveBroadcastStream(path).map((chunk) => waveform = waveform._add(chunk as Uint8List));
  }

  /// Lets the user pick an audio or video file. Returns a copy of it in the media cache.
  static Future<String?> pickFile() async {
    final path = "$mediaCacheDir/picked_${uid()}";
    return await _methods.invokeMethod<bool>('pickFile', path) ?? false ? path : null;
  }

  /// Asks for the permission to record, unless it was already given. Returns whether it is.
  static Future<bool> requestMicrophone() async => await _methods.invokeMethod<bool>('requestMicrophone') ?? false;
}

/// A recording of the microphone, for which the permission must have been given.
class SoundRecording {
  SoundRecording.start({required void Function(double level) onLevel, required void Function(Object error) onError}) {
    _subscription = SoundService._record
        .receiveBroadcastStream(path)
        .listen(
          (level) {
            if (!_started.isCompleted) _started.complete();
            onLevel(level as double);
          },
          onError: (Object e) {
            hasFailed = true;
            onError(e is PlatformException ? e.message ?? e.code : e);
          },
        );
  }

  /// The WAV file it's saved to, which is complete after [stop].
  final String path = "$mediaCacheDir/recording_${uid()}.wav";
  late final StreamSubscription<Object?> _subscription;
  bool hasFailed = false;
  final _started = Completer<void>();

  /// Completes once the microphone is recording. Never does if it fails.
  Future<void> get started => _started.future;

  /// Returns when the first sample was recorded, by the clock of [StickerPlayback.now].
  Future<Duration> stop() async {
    final start = await SoundService._methods.invokeMethod<int>('stopRecording');
    await _subscription.cancel();
    return Duration(microseconds: start!) - await _nativeTimeOffset();
  }

  /// Stops and deletes the file.
  Future<void> cancel() => _subscription.cancel();

  /// The difference between the clock of Android and the one of [StickerPlayback.now].
  static Future<Duration> _nativeTimeOffset() async {
    var best = const Duration(days: 1);
    var offset = Duration.zero;
    for (var i = 0; i < 5; i++) {
      final askedAt = StickerPlayback.now;
      final time = await SoundService._methods.invokeMethod<int>('nanoTime');
      final answeredAt = StickerPlayback.now;
      // The faster the answer, the more exact it is.
      if (answeredAt - askedAt >= best) continue;
      best = answeredAt - askedAt;
      offset = Duration(microseconds: time!) - (askedAt + answeredAt) ~/ 2;
    }
    return offset;
  }
}

/// The peaks of a sound over time.
class SoundWaveform {
  const SoundWaveform._(this._levels, this.length, this._peak);

  static final empty = SoundWaveform._(Uint8List(0), 0, 0);

  /// The time each level stands for.
  static const levelDuration = Duration(milliseconds: 20);

  /// Shared with the waveforms this one grew from, so only the first [length] ones are valid.
  final Uint8List _levels;
  final int length;
  final int _peak;

  SoundWaveform _add(Uint8List chunk) {
    final newLength = length + chunk.length;
    var levels = _levels;
    if (newLength > levels.length) levels = Uint8List(newLength * 2)..setRange(0, length, _levels);
    levels.setRange(length, newLength, chunk);
    return SoundWaveform._(levels, newLength, chunk.fold(_peak, math.max));
  }

  static double levelsIn(Duration duration) => duration.inMicroseconds / levelDuration.inMicroseconds;

  /// The highest level between two positions, relative to the loudest part of the sound. Null if it isn't loaded yet.
  double? peakBetween(double start, double end) {
    final from = math.max(0, start.floor());
    if (from >= length) return null;
    final to = end.ceil().clamp(from + 1, length);
    var peak = 0;
    for (var i = from; i < to; i++) {
      if (_levels[i] > peak) peak = _levels[i];
    }
    // So that silence looks like it.
    return peak / math.max(_peak, 12);
  }
}
