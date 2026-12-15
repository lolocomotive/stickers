import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/settings/settings.dart';
import 'package:stickers/src/util.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory root;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load();
    root = Directory.systemTemp.createTempSync("import_test").absolute;
    final path = root.path.replaceAll("\\", "/");
    packsDir = "$path/packs";
    previewsDir = "$path/previews";
    mediaCacheDir = "$path/media";
    tempDir = "$path/temp";
    for (final dir in [packsDir, previewsDir, mediaCacheDir, tempDir]) {
      Directory(dir).createSync();
    }
    packs = [];
    messenger.setMockMethodCallHandler(const MethodChannel('de.loicezt.stickers/methods'), (_) async => false);
  });

  tearDown(() => root.deleteSync(recursive: true));

  /// Unpacks every archive to [files] instead of reading it.
  void mockArchive(Map<String, String> files) {
    messenger.setMockMethodCallHandler(const MethodChannel('flutter_archive'), (call) async {
      for (final MapEntry(:key, :value) in files.entries) {
        File("${call.arguments["destinationDir"]}/$key")
          ..createSync(recursive: true)
          ..writeAsStringSync(value);
      }
      return null;
    });
  }

  const wastickers = {"title.txt": "Cats\n", "author.txt": "Me\n", "0.webp": "x", "1.webp": "x", "tray.png": "x"};

  test(".wastickers files are imported", () async {
    mockArchive(wastickers);
    final imported = await importPack(File("$tempDir/cats.wastickers"));
    expect(imported, packs);
    expect(imported.single.title, "Cats");
    expect(imported.single.author, "Me");
    expect(imported.single.stickers, hasLength(2));
    expect(imported.single.trayIcon, isNotNull);
  });

  test(".stickify files are imported", () async {
    Map<String, Object> pack(String id) => {
      "identifier": id,
      "name": id,
      "publisher": "Me",
      "tray_image_file": "tray.png",
      "image_data_version": "1",
      "stickers": [
        {"image_file": "0.webp", "emojis": []},
      ],
    };
    mockArchive({
      "export/contents.json": jsonEncode({
        "sticker_packs": [pack("a"), pack("b")],
      }),
      "export/0.webp": "x",
      "export/tray.png": "x",
    });
    final imported = await importPack(File("$tempDir/backup.stickify"));
    expect(imported.map((pack) => pack.title), ["a", "b"]);
    expect(packs, imported);
  });

  group("feedback", () {
    Future<void> import(WidgetTester tester, List<String> names) async {
      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(),
        ),
      );
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      var isDone = false;
      importPacksWithProgress(navigator, [for (final name in names) "$tempDir/$name"]).then((_) => isDone = true);
      // Dialogs wait for the user.
      for (var i = 0; i < 500 && !isDone && find.byType(ErrorDialog).evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 1));
      }
      await tester.pump(const Duration(seconds: 1));
    }

    // A single test, as saves wait for the previous one, which would be stuck in the fake time of another test.
    testWidgets("tells what was imported", (tester) async {
      mockArchive(wastickers);
      await import(tester, ["cats.wastickers"]);
      expect(find.text('Imported "Cats"'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await import(tester, ["a.wastickers", "b.wastickers"]);
      expect(find.text("Imported 2 packs"), findsOneWidget);
    });

    testWidgets("explains damaged files", (tester) async {
      mockArchive({"unrelated.txt": "x"});
      await import(tester, ["broken.zip"]);
      expect(find.text("Couldn't import sticker pack"), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(packs, isEmpty);
    });

    testWidgets("explains unsupported files", (tester) async {
      await import(tester, ["photo.jpg"]);
      expect(find.byType(ErrorDialog), findsOneWidget);
      expect(packs, isEmpty);
    });
  });
}
