import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/pack_issues.dart';
import 'package:stickers/src/settings/settings.dart';
import 'package:stickers/src/video/gif_transcoder.dart';
import 'package:whatsapp_stickers_plus/whatsapp_stickers.dart';

import 'native.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("every issue is explained in every language", () {
    for (final locale in Settings.supportedLocales) {
      final l10n = lookupAppLocalizations(Locale(locale));
      for (final type in StickerPackIssueType.values) {
        expect(describePackIssues(l10n, [StickerPackIssue(type, "")]), isNotEmpty);
      }
    }
  });

  test("stickers sharing an issue are grouped", () {
    final text = describePackIssues(lookupAppLocalizations(const Locale("en")), const [
      StickerPackIssue(StickerPackIssueType.tooFewStickers, ""),
      StickerPackIssue(StickerPackIssueType.stickerCorrupted, "", stickerIndex: 0),
      StickerPackIssue(StickerPackIssueType.tooManyEmojis, "", stickerIndex: 1),
      StickerPackIssue(StickerPackIssueType.stickerNotWebp, "", stickerIndex: 4),
    ]);
    final paragraphs = text.split("\n\n");
    expect(paragraphs, hasLength(3));
    expect(paragraphs[1], startsWith("Stickers 1, 5: "));
    expect(paragraphs[2], startsWith("Sticker 2: "));
  });

  group("re-encoding makes valid stickers out of", () {
    img.Image frame(int side, int duration, int red) =>
        img.Image(width: side, height: side, numChannels: 4, frameDuration: duration)
          ..clear(img.ColorRgba8(red, 0, 0, 255));

    Future<void> expectFixed(img.Image image) async {
      final sticker = img.encodeWebP(image);
      expect(await validateSticker(sticker, animated: true), isNotEmpty);
      final fixed = await GifTranscoder.fitSticker(sticker);
      expect(await validateSticker(fixed, animated: true), isEmpty);
    }

    test("still images", () => expectFixed(frame(512, 0, 100)));
    test("small images", () => expectFixed(frame(100, 100, 0)..addFrame(frame(100, 100, 200))));
    test("short frames", () => expectFixed(frame(512, 2, 0)..addFrame(frame(512, 2, 200))));
    test("long animations", () => expectFixed(frame(512, 7000, 0)..addFrame(frame(512, 7000, 200))));


    test("large files", () async {
      final random = Random(0);
      final noise = img.Image(width: 512, height: 512, numChannels: 4);
      for (final pixel in noise) {
        pixel.setRgba(random.nextInt(256), random.nextInt(256), random.nextInt(256), 255);
      }
      await expectFixed(noise);
    });

    test("noise, which can hardly be compressed", () async {
      final random = Random(0);
      img.Image? noise;
      for (int i = 0; i < 40; i++) {
        final frame = img.Image(width: 512, height: 512, numChannels: 4, frameDuration: 250);
        for (final pixel in frame) {
          final value = random.nextInt(1 << 25);
          pixel.setRgba(value & 255, (value >> 8) & 255, (value >> 16) & 255, (value >> 24) * 255);
        }
        noise == null ? noise = frame : noise.addFrame(frame);
      }
      await expectFixed(noise!);
    });
  }, skip: skipWithoutNativeLibrary);
}
