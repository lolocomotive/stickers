import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/pack_issues.dart';
import 'package:stickers/src/settings/settings.dart';
import 'package:stickers/src/video/gif_transcoder.dart';
import 'package:whatsapp_stickers_plus/whatsapp_stickers.dart';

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
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync("issues_test"));
    tearDown(() => dir.deleteSync(recursive: true));

    img.Image frame(int side, int duration, int red) =>
        img.Image(width: side, height: side, numChannels: 4, frameDuration: duration)
          ..clear(img.ColorRgba8(red, 0, 0, 255));

    Future<void> expectFixed(img.Image image) async {
      final file = File("${dir.path}/a.webp")..writeAsBytesSync(img.encodeWebP(image));
      expect(await validateSticker(file.readAsBytesSync(), animated: true), isNotEmpty);
      final fixed = await GifTranscoder.transcodeWebpWithOverlay(
        webpPath: file.path,
        overlayBytes: img.encodePng(img.Image(width: 512, height: 512, numChannels: 4)),
      );
      expect(await validateSticker(fixed, animated: true), isEmpty);
    }

    test("still images", () => expectFixed(frame(512, 0, 100)));
    test("small images", () => expectFixed(frame(100, 100, 0)..addFrame(frame(100, 100, 200))));
    test("short frames", () => expectFixed(frame(512, 2, 0)..addFrame(frame(512, 2, 200))));
    test("long animations", () => expectFixed(frame(512, 7000, 0)..addFrame(frame(512, 7000, 200))));

    test("a single frame, still or animated", () async {
      final still = img.encodeWebP(frame(512, 0, 100));
      final fixed = ensureAnimated(still);
      expect(await validateSticker(fixed, animated: true), isEmpty);
      expect(ensureAnimated(fixed), same(fixed));

      // Drop the second frame, both have the same size.
      final frameSize = ByteData.sublistView(fixed).getUint32(12 + 18 + 14 + 4, Endian.little) + 8;
      final single = fixed.sublist(0, fixed.length - frameSize);
      ByteData.sublistView(single).setUint32(4, single.length - 8, Endian.little);
      expect(WebpInfo.parse(single).frameDurations, hasLength(1));
      expect(await validateSticker(ensureAnimated(single), animated: true), isEmpty);
    });
  });
}
