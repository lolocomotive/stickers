import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart' show RangeValues;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:stickers/src/video/gif_frames.dart';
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

    test("keep what doesn't change from one frame to the next", () {
      const black = [0, 0, 0], white = [255, 255, 255], red = [255, 0, 0];
      final gif = Uint8List.fromList([
        ..."GIF89a".codeUnits, 2, 0, 2, 0, 0, 0, 0,
        // Black becomes the transparent color, which must not make the black pixels of the first frame transparent.
        ..._gifFrame([black, red], [0, 0, 0, 1]),
        ..._gifFrame([white, black], [0, 1, 1, 1], transparent: 1),
        0x3b,
      ]);
      final frames = [
        for (final frame in GifFrames.parse(gif)!)
          [for (final pixel in frame) [pixel.r, pixel.g, pixel.b, pixel.a]],
      ];
      expect(frames, [
        [[...black, 255], [...black, 255], [...black, 255], [...red, 255]],
        [[...white, 255], [...black, 255], [...black, 255], [...red, 255]],
      ]);
    });
  });
}

/// A frame of 2x2 [pixels], which are indices of [colors].
List<int> _gifFrame(List<List<int>> colors, List<int> pixels, {int? transparent}) {
  // Codes of 3 bits. Starting over (4) every 2 pixels keeps them from getting longer, and 5 is the end.
  final codes = [4, pixels[0], pixels[1], 4, pixels[2], pixels[3], 5];
  var bits = 0;
  for (final (i, code) in codes.indexed) {
    bits |= code << (3 * i);
  }
  return [
    0x21, 0xf9, 4, transparent == null ? 4 : 5, 10, 0, transparent ?? 0, 0,
    0x2c, 0, 0, 0, 0, 2, 0, 2, 0, 0x80, ...colors.expand((color) => color),
    2, 3, bits & 255, bits >> 8 & 255, bits >> 16, 0,
  ];
}
