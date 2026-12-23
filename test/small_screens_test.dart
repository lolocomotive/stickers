import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_editor/image_editor.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/accent_color_dialog.dart';
import 'package:stickers/src/dialogs/confirm_leave_dialog.dart';
import 'package:stickers/src/dialogs/create_pack_dialog.dart';
import 'package:stickers/src/dialogs/delete_confirm_dialog.dart';
import 'package:stickers/src/dialogs/edit_pack_dialog.dart';
import 'package:stickers/src/dialogs/edit_quickmode_defaults_dialog.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/dialogs/export_pack_dialog.dart';
import 'package:stickers/src/dialogs/export_sticker_dialog.dart';
import 'package:stickers/src/dialogs/sticker_dialog.dart';
import 'package:stickers/src/fonts_api/fonts_registry.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/fonts_manager_page.dart';
import 'package:stickers/src/pages/sticker_packs_page.dart';
import 'package:stickers/src/settings/settings.dart';
import 'package:stickers/src/widgets/text_layer.dart';

/// Nothing must overflow on a small screen, also with a keyboard, which most layouts found by fuzz/run.dart did.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUpAll(() async {
    // The font of tests is much wider than any other.
    final flutter = Platform.environment["FLUTTER_ROOT"]!;
    final font = File("$flutter/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf").readAsBytesSync();
    final loader = FontLoader("Roboto")..addFont(Future.value(ByteData.sublistView(font)));
    await loader.load();

    final fonts = Directory.systemTemp.createTempSync("small_screens_test_fonts");
    addTearDown(() => fonts.deleteSync(recursive: true));
    dataDir = bundledFontsDir = fonts.path.replaceAll("\\", "/");
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.fluttercandies/image_editor"),
      (call) async => File(call.arguments["path"] as String).uri.pathSegments.last.replaceAll(".ttf", ""),
    );
    await FontsRegistry.init();
    await FontsRegistry.save();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load();
    root = Directory.systemTemp.createTempSync("small_screens_test");
    packsDir = dataDir = previewsDir = mediaCacheDir = cacheDir = root.path.replaceAll("\\", "/");
    packs = [];
  });

  tearDown(() => root.deleteSync(recursive: true));

  final longText = List.filled(60, "a very long name").join(" ");
  StickerPack pack() => StickerPack(
    longText,
    longText,
    "pack",
    [
      Sticker("$packsDir/0.webp", ["x"], null),
    ],
    "1",
    false,
  );

  final widgets = <String, Widget Function()>{
    "AccentColorDialog": () => const AccentColorDialog(),
    "ConfirmLeaveDialog": () => const ConfirmLeaveDialog(),
    "CreatePackDialog": () => CreatePackDialog(packs),
    "DeleteConfirmDialog": () => DeleteConfirmDialog(longText),
    "EditPackDialog": () => EditPackDialog(pack()),
    "TrayIconMethodSelector": () => TrayIconMethodSelector(pack: pack()),
    "EditQuickmodeDefaultsDialog": () => EditQuickmodeDefaultsDialog(),
    "ErrorDialog": () => ErrorDialog(title: longText, message: longText),
    "ExportPackDialog": () => const ExportPackDialog(),
    "ExportStickerDialog": () => const ExportStickerDialog(),
    "StickerDialog": () => StickerDialog(pack(), 0),
    "EditFontDialog": () => EditFontDialog(FontsRegistryEntry(longText, FontType.custom)),
    "GoogleFontsConfirmationDialog": () => const GoogleFontsConfirmationDialog(),
    "StickerPacksPage": () => const StickerPacksPage(),
    "TextLayer": () => Center(
      child: SizedBox.square(
        dimension: 250,
        child: TextLayer(
          EditorText(
            text: longText,
            transform: Matrix4.identity(),
            fontSize: 40,
            textColor: Colors.white,
            fontName: "Roboto",
            outlineColor: Colors.black,
            outlineWidth: 2,
            background: Colors.red,
          ),
          rbKey: GlobalKey(),
          openNextFrame: false,
        ),
      ),
    ),
  };

  for (final MapEntry(key: name, value: create) in widgets.entries) {
    testWidgets("$name fits", (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final (size, keyboard) in const [(Size(320, 640), 280.0), (Size(640, 320), 200.0)]) {
        for (final inset in [0.0, keyboard]) {
          for (final locale in AppLocalizations.supportedLocales) {
            tester.view.physicalSize = size;
            tester.view.viewInsets = FakeViewPadding(bottom: inset);
            await tester.pumpWidget(
              MaterialApp(
                key: UniqueKey(),
                theme: ThemeData(fontFamily: "Roboto"),
                locale: locale,
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Material(child: create()),
              ),
            );
            await tester.pump(const Duration(seconds: 1));
            expect(tester.takeException(), isNull, reason: "$size, $locale, keyboard of $inset");
          }
        }
      }
    });
  }

  testWidgets("a text layer stays at the same place when it fits", (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox.square(
            dimension: 250,
            child: TextLayer(
              EditorText(
                text: "abc",
                transform: Matrix4.identity(),
                fontSize: 40,
                textColor: Colors.white,
                fontName: "FlutterTest",
                outlineColor: Colors.black,
                outlineWidth: 2,
                background: Colors.transparent,
              ),
              rbKey: GlobalKey(),
              openNextFrame: false,
            ),
          ),
        ),
      ),
    );
    expect(tester.getCenter(find.text("abc").first), tester.getCenter(find.byType(TextLayer)));
    expect(tester.getSize(find.text("abc").first), const Size(120, 40));
  });
}
