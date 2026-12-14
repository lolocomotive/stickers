import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/sound/sound_player.dart';
import 'package:stickers/src/sound/sound_service.dart';
import 'package:stickers/src/sound/sticker_playback.dart';
import 'package:stickers/src/util.dart';

/// Measures how late sounds are recorded, by playing chirps and looking for them in a recording.
///
/// They are played and recorded like the sounds of stickers, so this is what is needed to have those in sync.
abstract final class RecordingLatency {
  /// The latencies that can be measured, in milliseconds.
  static const min = -200, max = 400;

  static const _sampleRate = 48000;

  /// The sounds are compared at a lower rate, which is much faster and still exact enough.
  static const _step = 4;

  /// When the chirps start, in milliseconds. The distances differ, so that they can't be mistaken for each other.
  static const _chirps = [500, 930, 1430, 1810, 2370];
  static const _chirpDuration = 40;
  static const _duration = Duration(milliseconds: 2800);

  /// The microphone permission must have been given. Returns null if the chirps can't be heard.
  static Future<int?> measure() async {
    StickerSounds.stop();
    final path = "$mediaCacheDir/chirps_${uid()}.wav";
    SoundPlayer? player;
    SoundRecording? recording;
    try {
      await File(path).writeAsBytes(createChirps());
      Object? error;
      recording = SoundRecording.start(onLevel: (_) {}, onError: (e) => error = e);
      await recording.started.timeout(
        const Duration(seconds: 3),
        onTimeout: () => throw error ?? "The microphone doesn't respond",
      );

      player = SoundPlayer(path, end: _duration);
      await player.play();
      // When the sound started, by the position of the player, which the stickers follow.
      final starts = <Duration>[];
      final playing = Stopwatch()..start();
      while (playing.elapsed < _duration + const Duration(milliseconds: max + 200)) {
        await Future.delayed(const Duration(milliseconds: 50));
        final askedAt = StickerPlayback.now;
        final position = await player.exactPosition;
        final answeredAt = StickerPlayback.now;
        if (position == null || position <= Duration.zero || position >= _duration) continue;
        starts.add((askedAt + answeredAt) ~/ 2 - position);
      }
      final firstSampleAt = await recording.stop();
      if (error != null) throw error!;
      if (starts.isEmpty) return null;
      starts.sort();
      final offset = starts[starts.length ~/ 2] - firstSampleAt;
      final bytes = await File(recording.path).readAsBytes();
      return await Isolate.run(() => findLatency(bytes, offset));
    } finally {
      player?.dispose();
      await recording?.cancel();
      for (final file in [path, ?recording?.path]) {
        File(file).delete().ignore();
      }
    }
  }

  /// A WAV file with the chirps.
  @visibleForTesting
  static Uint8List createChirps() {
    const headerSize = 44;
    final count = _sampleRate * _duration.inMilliseconds ~/ 1000;
    final data = ByteData(headerSize + count * 2);
    void tag(int offset, String value) {
      for (var i = 0; i < 4; i++) {
        data.setUint8(offset + i, value.codeUnitAt(i));
      }
    }

    tag(0, "RIFF");
    data.setUint32(4, headerSize - 8 + count * 2, Endian.little);
    tag(8, "WAVE");
    tag(12, "fmt ");
    data.setUint32(16, 16, Endian.little);
    // PCM, mono
    data.setUint16(20, 1, Endian.little);
    data.setUint16(22, 1, Endian.little);
    data.setUint32(24, _sampleRate, Endian.little);
    data.setUint32(28, _sampleRate * 2, Endian.little);
    data.setUint16(32, 2, Endian.little);
    data.setUint16(34, 16, Endian.little);
    tag(36, "data");
    data.setUint32(40, count * 2, Endian.little);

    final chirp = _createChirp(_sampleRate);
    for (final start in _chirps) {
      final first = start * _sampleRate ~/ 1000;
      for (var i = 0; i < chirp.length; i++) {
        data.setInt16(headerSize + (first + i) * 2, (chirp[i] * 26000).round(), Endian.little);
      }
    }
    return data.buffer.asUint8List();
  }

  /// Rises from 800 to 3500 Hz, which small speakers play well, and fades in and out.
  static Float64List _createChirp(int sampleRate) {
    final count = sampleRate * _chirpDuration ~/ 1000;
    const duration = _chirpDuration / 1000;
    return Float64List.fromList([
      for (var i = 0; i < count; i++)
        math.sin(2 * math.pi * (800 * i / sampleRate + (3500 - 800) / (2 * duration) * math.pow(i / sampleRate, 2))) *
            math.pow(math.sin(math.pi * i / count), 2),
    ]);
  }

  /// Looks for the chirps in the WAV file [recording], in which they should start after [offset].
  ///
  /// Returns how many milliseconds later they are, or null if they can't be found.
  @visibleForTesting
  static int? findLatency(Uint8List recording, Duration offset) {
    const rate = _sampleRate ~/ _step;
    final input = ByteData.sublistView(recording, 44);
    final samples = Float64List(input.lengthInBytes ~/ 2 ~/ _step);
    for (var i = 0; i < samples.length; i++) {
      var sum = 0;
      for (var j = 0; j < _step; j++) {
        sum += input.getInt16((i * _step + j) * 2, Endian.little);
      }
      samples[i] = sum / _step;
    }
    final chirp = _createChirp(rate);
    final chirpEnergy = chirp.fold(0.0, (sum, value) => sum + value * value);

    final latencies = <double>[];
    for (final start in _chirps) {
      final expected = (offset.inMicroseconds + start * 1000) * rate / 1e6;
      var bestScore = 0.0;
      double? best;
      for (var i = (expected + min * rate / 1000).ceil(); i <= expected + max * rate / 1000; i++) {
        if (i < 0 || i + chirp.length > samples.length) continue;
        var product = 0.0, energy = 1.0;
        for (var j = 0; j < chirp.length; j++) {
          final sample = samples[i + j];
          product += sample * chirp[j];
          energy += sample * sample;
        }
        // 1 if both are the same, regardless of the volume. Speakers may invert the sound.
        final score = product.abs() / math.sqrt(energy * chirpEnergy);
        if (score > bestScore) {
          bestScore = score;
          best = (i - expected) * 1000 / rate;
        }
      }
      if (best != null && bestScore > .3) latencies.add(best);
    }

    // Noise is found at random positions, the chirps are all equally late.
    if (latencies.length < 3) return null;
    latencies.sort();
    final median = latencies[latencies.length ~/ 2];
    final matching = latencies.where((latency) => (latency - median).abs() < 8);
    if (matching.length < 3) return null;
    return (matching.reduce((a, b) => a + b) / matching.length).round();
  }
}
