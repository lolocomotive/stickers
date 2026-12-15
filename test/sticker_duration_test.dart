import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart' show RangeValues;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:stickers/src/video/gif_transcoder.dart';
import 'package:stickers/src/video/trim_limit.dart';
import 'package:whatsapp_stickers_plus/whatsapp_stickers.dart';

import 'native.dart';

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

    /// The duration of a sticker made from a GIF of [frames], as it's saved and as it's given to WhatsApp.
    Future<int> stickerDuration(int frames, int frameMs, {double speed = 1, Duration start = Duration.zero}) async {
      final gif = img.Image(width: 8, height: 8, frameDuration: frameMs);
      for (int i = 1; i < frames; i++) {
        gif.addFrame(img.Image(width: 8, height: 8, frameDuration: frameMs)..clear(img.ColorRgb8(i * 20, 0, 0)));
      }
      final file = File("${dir.path}/a.gif")..writeAsBytesSync(img.encodeGif(gif));
      final info = await GifTranscoder.inspect(file.path);
      expect(info!.duration.inMilliseconds, frames * frameMs);
      final sticker = await GifTranscoder.createSticker(file.path, speed: speed, start: start, end: info.duration);
      final duration = WebpInfo.parse(sticker).totalDuration;
      final fitted = await GifTranscoder.fitSticker(sticker);
      expect(await validateSticker(fitted, animated: true), isEmpty);
      expect(WebpInfo.parse(fitted).totalDuration, duration);
      return duration;
    }

    test("are cut at 10 seconds", () async {
      expect(await stickerDuration(8, 1500), 10000);
      expect(await stickerDuration(8, 1500, speed: 0.5), 10000);
    });

    test("keep their duration when shorter", () async {
      expect(await stickerDuration(4, 500), 2000);
      expect(await stickerDuration(8, 1500, speed: 2), 6000);
    });

    test("start within a frame", () async {
      expect(await stickerDuration(4, 500, start: const Duration(milliseconds: 700)), 1300);
    });

    test("are animated even if nothing moves", () async {
      // The duration that the encoder gives to a single frame.
      expect(await stickerDuration(1, 800), 800);
    });

    test("keep what doesn't change from one frame to the next", () async {
      const black = [0, 0, 0], white = [255, 255, 255], red = [255, 0, 0];
      final gif = Uint8List.fromList([
        ..."GIF89a".codeUnits, 2, 0, 2, 0, 0, 0, 0,
        // Black becomes the transparent color, which must not make the black pixels of the first frame transparent.
        ..._gifFrame([black, red], [0, 0, 0, 1]),
        ..._gifFrame([white, black], [0, 1, 1, 1], transparent: 1),
        0x3b,
      ]);
      final path = "${dir.path}/b.gif";
      File(path).writeAsBytesSync(gif);
      final (width, height, thumbnails) = await GifTranscoder.thumbnails(path, 2, 2);
      expect((width, height), (2, 2));
      final frames = [
        for (final pixels in thumbnails) [for (int i = 0; i < 16; i += 4) pixels.sublist(i, i + 4)],
      ];
      expect(frames, [
        [[...black, 255], [...black, 255], [...black, 255], [...red, 255]],
        [[...white, 255], [...black, 255], [...black, 255], [...red, 255]],
      ]);
    });

    test("can be damaged", () async {
      final path = "${dir.path}/c.gif";
      File(path).writeAsBytesSync([..."GIF89a".codeUnits, 2, 0, 2, 0, 0, 0, 0, 0x2c, 1]);
      expect(await GifTranscoder.inspect(path), isNull);
      await expectLater(
        GifTranscoder.createSticker(path, end: const Duration(seconds: 1)),
        throwsFormatException,
      );
    });
  }, skip: skipWithoutNativeLibrary);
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
