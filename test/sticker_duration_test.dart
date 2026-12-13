import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart' show RangeValues;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:stickers/src/video/gif_transcoder.dart';
import 'package:stickers/src/video/trim_limit.dart';

/// Frame durations of an animated WebP.
List<int> frameDurations(Uint8List webp) {
  final data = ByteData.sublistView(webp);
  final durations = <int>[];
  for (int pos = 12; pos + 8 <= webp.length;) {
    final size = data.getUint32(pos + 4, Endian.little);
    if (String.fromCharCodes(webp, pos, pos + 4) == "ANMF") {
      durations.add(data.getUint32(pos + 8 + 12, Endian.little) & 0xffffff);
    }
    pos += 8 + size + (size & 1);
  }
  return durations;
}

void main() {
  group("trim range", () {
    test("is unlimited for short clips", () {
      expect(maxTrimSpan(const Duration(seconds: 8), 1), 1);
      expect(maxTrimSpan(Duration.zero, 1), 1);
    });

    test("depends on the speed", () {
      expect(maxTrimSpan(const Duration(seconds: 40), 1), 0.25);
      expect(maxTrimSpan(const Duration(seconds: 40), 2), 0.5);
      expect(maxTrimSpan(const Duration(seconds: 40), 0.5), 0.125);
    });

    test("moves the handle that isn't dragged", () {
      expect(limitTrimRange(const RangeValues(0.5, 1), 0.25), const RangeValues(0.5, 0.75));
      expect(limitTrimRange(const RangeValues(0.5, 1), 0.25, keepEnd: true), const RangeValues(0.75, 1));
      expect(limitTrimRange(const RangeValues(0.5, 0.6), 0.25), const RangeValues(0.5, 0.6));
    });
  });

  group("GIF stickers", () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync("gif_test"));
    tearDown(() => dir.deleteSync(recursive: true));

    Future<int> transcodedDuration(int frames, int frameMs, {double speed = 1}) async {
      final gif = img.Image(width: 8, height: 8, frameDuration: frameMs);
      for (int i = 1; i < frames; i++) {
        gif.addFrame(img.Image(width: 8, height: 8, frameDuration: frameMs)..clear(img.ColorRgb8(i * 10, 0, 0)));
      }
      final file = File("${dir.path}/a.gif")..writeAsBytesSync(img.encodeGif(gif));
      final webp = await GifTranscoder.transcodeToWebP(gifPath: file.path, speed: speed);
      return frameDurations(webp).reduce((a, b) => a + b);
    }

    test("are cut at 10 seconds", () async {
      expect(await transcodedDuration(8, 1500), 10000);
      expect(await transcodedDuration(8, 1500, speed: 0.5), 10000);
    });

    test("keep their duration when shorter", () async {
      expect(await transcodedDuration(4, 500), 2000);
      expect(await transcodedDuration(8, 1500, speed: 2), 6000);
    });
  });
}
