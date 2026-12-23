import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/src/fonts_api/fonts_registry.dart';
import 'package:stickers/src/globals.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("reads the registry without loading the fonts", () async {
    final root = Directory.systemTemp.createTempSync("fonts_registry_test");
    addTearDown(() => root.deleteSync(recursive: true));
    dataDir = root.path.replaceAll("\\", "/");
    fontsCacheDir = "$dataDir/cache/fonts";
    Directory(fontsCacheDir).createSync(recursive: true);
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.fluttercandies/image_editor"),
      (call) async => calls.add(call),
    );

    final font = File("assets/fonts/Lobster.ttf");
    font.copySync("$dataDir/installed.ttf");
    font.copySync("$fontsCacheDir/Preview.ttf");
    Map<String, Object?> entry(String family, String type, {String? font, String? preview}) => {
      "family": family,
      "type": "FontType.$type",
      "fontFile": font,
      "previewFile": preview,
      "sizeMultiplier": 1.0,
      "display": family,
    };
    final config = File("$dataDir/fonts.json");
    config.writeAsStringSync(
      jsonEncode([
        entry("sans-serif", "bundled"),
        // Older versions copied the bundled fonts.
        entry("Lobster", "bundled", font: "bundled_fonts/Lobster.ttf"),
        entry("Pacifico", "bundled"),
        entry("Installed", "googleFont", font: "installed.ttf"),
        entry("Missing", "custom", font: "missing.ttf"),
        entry("Preview", "googleFont", preview: "cache/fonts/Preview.ttf"),
        entry("Deleted preview", "googleFont", preview: "cache/fonts/Deleted.ttf"),
      ]),
    );

    await FontsRegistry.init();
    expect(FontsRegistry.fontCount, 5);
    expect(FontsRegistry.get("Pacifico")!.isInstalled, isTrue);
    expect(FontsRegistry.get("Preview")!.isInstalled, isFalse);

    // The missing file must not keep the others from being loaded.
    await FontsRegistry.loadInstalled();
    expect(calls, isEmpty);

    expect(await FontsRegistry.loadPreview("Preview"), isTrue);
    expect(FontsRegistry.get("Preview")!.isPreviewLoaded, isTrue);
    expect(await FontsRegistry.loadPreview("Deleted preview"), isFalse);
    expect(await FontsRegistry.loadPreview("Unknown"), isFalse);

    await FontsRegistry.save();
    final saved = [for (final font in jsonDecode(config.readAsStringSync()) as List) font["family"]];
    expect(saved, [
      "sans-serif",
      "Lobster",
      "Pacifico",
      "Installed",
      "Missing",
      "Preview",
      "Deleted preview",
    ]);
  });
}
