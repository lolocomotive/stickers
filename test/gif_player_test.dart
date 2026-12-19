import 'dart:io';
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:stickers/src/video/gif_player.dart';
import 'package:stickers/src/video/gif_transcoder.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync("gif_player_test"));
  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets("GIFs play in the chosen range", (tester) async {
    // The frame i has a red value of 40 * i, and lasts 100 ms.
    final gif = img.Image(width: 4, height: 4, frameDuration: 100);
    for (int i = 1; i < 6; i++) {
      gif.addFrame(img.Image(width: 4, height: 4, frameDuration: 100)..clear(img.ColorRgb8(i * 40, 0, 0)));
    }
    final path = "${dir.path}/a.gif";
    File(path).writeAsBytesSync(img.encodeGif(gif));

    final info = GifInfo(
      size: const Size(4, 4),
      frameDurations: List.filled(6, const Duration(milliseconds: 100)),
    );
    final player = (await tester.runAsync(() async {
      final player = GifPlayer(path, info);
      await Future.delayed(const Duration(milliseconds: 200));
      return player;
    }))!;
    Future<int> shown() async {
      final pixels = await tester.runAsync(() => player.image!.toByteData());
      return (pixels!.getUint8(0) / 40).round();
    }

    Future<int> after(int ms) async {
      await tester.pump(Duration(milliseconds: ms));
      // Decoding needs real time, and more than one frame can be decoded.
      for (int i = 0; i < 8; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      return shown();
    }

    await tester.pump(); // Starts the clock
    expect([await shown(), for (int i = 0; i < 6; i++) await after(100)], [0, 1, 2, 3, 4, 5, 0]);

    player.setRange(const Duration(milliseconds: 200), const Duration(milliseconds: 400));
    expect([for (int i = 0; i < 4; i++) await after(100)], [2, 3, 2, 3]);

    player.isPlaying = false;
    expect([await after(100), await after(100)], [3, 3]);
    player.seek(const Duration(milliseconds: 150)); // Backwards
    expect(await after(0), 1);

    player.setRange(Duration.zero, const Duration(milliseconds: 600));
    player.speed = 2;
    player.isPlaying = true;
    expect(await after(100), 3);

    player.dispose();
  });

  testWidgets("GIFs with a single frame are shown", (tester) async {
    final path = "${dir.path}/a.gif";
    File(path).writeAsBytesSync(img.encodeGif(img.Image(width: 4, height: 4)..clear(img.ColorRgb8(200, 0, 0))));
    final info = GifInfo(size: const Size(4, 4), frameDurations: const [Duration(milliseconds: 100)]);
    final pixels = await tester.runAsync(() async {
      final player = GifPlayer(path, info);
      await Future.delayed(const Duration(milliseconds: 200));
      final pixels = await player.image?.toByteData();
      player.dispose();
      return pixels;
    });
    expect(pixels?.getUint8(0), 200);
  });
}
