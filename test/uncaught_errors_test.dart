import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_handler/share_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/app.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/delete_confirm_dialog.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/fonts_api/fonts_registry.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/fonts_manager_page.dart';
import 'package:stickers/src/pages/sticker_packs_page.dart';
import 'package:stickers/src/settings/settings.dart';
import 'package:stickers/src/widgets/sticker_pack_preview_card.dart';

/// Errors found by fuzzing, see fuzz/run.dart.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load();
    root = Directory.systemTemp.createTempSync("uncaught_errors_test").absolute;
    final path = root.path.replaceAll("\\", "/");
    dataDir = path;
    packsDir = "$path/packs";
    cacheDir = "$path/cache";
    previewsDir = "$cacheDir/previews";
    mediaCacheDir = "$cacheDir/media";
    tempDir = "$path/temp";
    bundledFontsDir = "$path/fonts";
    for (final dir in [packsDir, previewsDir, mediaCacheDir, tempDir, bundledFontsDir]) {
      Directory(dir).createSync(recursive: true);
    }
    packs = [];
    for (final channel in ['de.loicezt.stickers/methods', 'com.fluttercandies/image_editor']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(channel),
        (call) async => call.method == 'registerFont'
            ? File(call.arguments['path'] as String).uri.pathSegments.last.replaceAll('.ttf', '')
            : null,
      );
    }
  });

  tearDown(() => root.deleteSync(recursive: true));

  Widget app(Widget home) => MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  );

  StickerPack pack(String title, int count) => StickerPack(
    title,
    "a",
    title,
    [
      for (var i = 0; i < count; i++) Sticker("$packsDir/$title/$i.webp", ["x"], null),
    ],
    "1",
    false,
  );

  SharedMedia share(String name, SharedAttachmentType type) {
    final file = File("$tempDir/$name")..writeAsStringSync("damaged");
    return SharedMedia(
      attachments: [SharedAttachment(path: file.path.replaceAll("\\", "/"), type: type)],
    );
  }

  /// Files need real time.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets("dismissing the dialog to delete a font keeps it", (tester) async {
    await tester.runAsync(FontsRegistry.init);
    final count = FontsRegistry.fontCount;
    expect(count, isPositive);
    await tester.pumpWidget(app(const FontsManagerPage()));
    await tester.tap(find.byIcon(Icons.delete).first);
    await tester.pumpAndSettle();
    expect(find.byType(DeleteConfirmDialog), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byType(DeleteConfirmDialog), findsNothing);
    expect(tester.takeException(), isNull);
    expect(FontsRegistry.fontCount, count);
    // Saving the registry is delayed.
    await tester.pump(FontsRegistry.cooldown);
    await settle(tester);
  });

  testWidgets("a pack can be scrolled while its stickers are deleted", (tester) async {
    final cardPack = pack("Pack", 30);
    await tester.pumpWidget(app(Scaffold(body: StickerPackPreviewCard(cardPack, () {}))));
    cardPack.stickers.removeRange(1, 30);
    await tester.drag(find.byType(ListView), const Offset(-1500, 0));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets("selected packs disappear as soon as they are deleted", (tester) async {
    packs = [pack("First", 0), pack("Second", 0)];
    await tester.pumpWidget(app(const StickerPacksPage()));
    for (final title in ["First", "Second"]) {
      title == "First" ? await tester.longPress(find.text(title)) : await tester.tap(find.text(title));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byIcon(Icons.delete));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Delete"));
    await tester.pump();
    expect(packs, isEmpty);
    expect(find.text("First"), findsNothing);
    await settle(tester);
  });

  group("media shared with the app", () {
    late _ShareHandler handler;
    setUp(() => ShareHandlerPlatform.instance = handler = _ShareHandler());

    testWidgets("is refused if it isn't supported, also when the app is opened with it", (tester) async {
      handler.initial = share("sound.ogg", SharedAttachmentType.audio);
      await tester.pumpWidget(const StickersApp());
      await settle(tester);
      expect(find.byType(ErrorDialog), findsOneWidget);
    });

    testWidgets("is refused in quick mode if it's damaged, without creating a pack", (tester) async {
      settings.quickMode.value = true;
      await tester.pumpWidget(const StickersApp());
      await settle(tester);
      handler.shared.add(share("image.png", SharedAttachmentType.image));
      await settle(tester);
      expect(find.byType(ErrorDialog), findsOneWidget);
      expect(packs, isEmpty);
    });

    testWidgets("can be received while the home page is being replaced", (tester) async {
      await tester.pumpWidget(const StickersApp());
      await settle(tester);
      for (var i = 0; i < 2; i++) {
        handler.shared.add(SharedMedia());
        await settle(tester);
      }
      expect(tester.takeException(), isNull);
    });
  });
}

class _ShareHandler extends ShareHandlerPlatform {
  SharedMedia? initial;
  final shared = StreamController<SharedMedia>.broadcast();

  @override
  Future<SharedMedia?> getInitialSharedMedia() async => initial;

  @override
  Stream<SharedMedia> get sharedMediaStream => shared.stream;
}
