import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_editor/image_editor.dart';
import 'package:stickers/src/data/storage.dart';
import 'package:stickers/src/globals.dart';

enum FontType { bundled, custom, googleFont }

/// Name of the file holding [family], without characters that aren't safe in file names.
String fontFileName(String family) => "${family.replaceAll(RegExp(r"[^ \-_a-zA-Z0-9]"), "_")}.ttf";

/// Register a single font to the image editor plugin
/// Returns the font file path.
Future<String?> registerFont(FontsRegistryEntry entry) async {
  File fontFile = File(entry.fontFile!);
  if (!await fontFile.exists()) {
    throw Exception("Font file doesn't exist");
  }
  final registeredName = await FontManager.registerFont(fontFile, entry.family);
  if (registeredName != entry.family) {
    throw Exception("Registered Name and font name do not match!\n$registeredName != ${entry.family}!");
  }
  debugPrint("Registered font ${entry.family}");
  return fontFile.path;
}

/// Installs the font file [source] as [family] to the registry, the engine and the
/// image editor plugin, unless the font is already installed.
Future<void> installFont(
  File source,
  String family, {
  FontType type = FontType.custom,
  double sizeMultiplier = 1,
  String? display,
}) async {
  final existing = FontsRegistry.get(family);
  if (existing != null &&
      (existing.type == FontType.bundled || (existing.fontFile != null && await File(existing.fontFile!).exists()))) {
    return;
  }
  await Directory(customFontsDir).create(recursive: true);
  final dest = await source.copy("$customFontsDir/${fontFileName(family)}");
  final loader = FontLoader(family);
  loader.addFont(dest.readAsBytes().then((bytes) => ByteData.view(bytes.buffer)));
  await loader.load();
  // Keeps the preview file of a font that was only browsed.
  final entry = existing ?? FontsRegistryEntry(family, type, display: display);
  entry
    ..fontFile = dest.path
    ..sizeMultiplier = sizeMultiplier;
  FontsRegistry.put(family, entry);
  await registerFont(entry);
}

final List<FontsRegistryEntry> _bundledFonts = [
  FontsRegistryEntry("sans-serif", FontType.bundled, display: "Classic"),
  FontsRegistryEntry("Saira Stencil One", FontType.bundled, display: "Stencil"),
  FontsRegistryEntry("Lobster", FontType.bundled, display: "Lobster"),
  FontsRegistryEntry("Press Start 2P", FontType.bundled, display: "Game", sizeMultiplier: .7),
  FontsRegistryEntry("Racing Sans One", FontType.bundled, display: "Racing"),
  FontsRegistryEntry("Unifraktur Maguntia", FontType.bundled, display: "Gothic"),
  FontsRegistryEntry("Roboto Mono", FontType.bundled, display: "type", sizeMultiplier: .8),
  FontsRegistryEntry("DM Serif Text", FontType.bundled, display: "Serif"),
  FontsRegistryEntry("Pacifico", FontType.bundled, display: "Pacifico"),
  FontsRegistryEntry("Sacramento", FontType.bundled, display: "Sacramento"),
  FontsRegistryEntry("Passions Conflict", FontType.bundled, display: "Passion", sizeMultiplier: 1.4),
  FontsRegistryEntry("Island Moments", FontType.bundled, display: "Island", sizeMultiplier: 1.3),
];

class FontsRegistryEntry {
  String family;
  String? display;

  /// Whether the font at [previewFile] is registered to the engine.
  bool isPreviewLoaded = false;
  String? previewFile;
  String? fontFile;
  FontType type;
  double sizeMultiplier;

  FontsRegistryEntry(this.family, this.type,
      {this.previewFile, this.fontFile, this.sizeMultiplier = 1, this.display});

  /// Whether the user can choose the font for text, unlike those of which only the preview was downloaded.
  bool get isInstalled => type == FontType.bundled || fontFile != null;

  /// Paths are stored relative to [dataDir].
  Map<String, dynamic> toJson() {
    return {
      'family': family,
      'previewFile': previewFile == null ? null : relativePath(previewFile!, dataDir),
      'fontFile': fontFile == null ? null : relativePath(fontFile!, dataDir),
      'type': type.toString(),
      'sizeMultiplier': sizeMultiplier,
      'display': display,
    };
  }

  factory FontsRegistryEntry.fromJson(Map<String, dynamic> json) {
    return FontsRegistryEntry(
      json['family'],
      FontType.values.firstWhere((element) => element.toString() == json['type']),
      previewFile: json['previewFile'] == null ? null : resolvePath(json['previewFile'], dataDir),
      fontFile: json['fontFile'] == null ? null : resolvePath(json['fontFile'], dataDir),
      sizeMultiplier: json['sizeMultiplier'],
      display: json['display'],
    );
  }
}

/// Used to handle fonts in the app
/// There's a map and a list, as we have to look up the fonts by name and by index in different parts of the app.
/// This keeps it neatly organized
class FontsRegistry {
  /// Entries contains all the fonts downloaded by the user and the preview fonts the app automatically downloads on
  /// the google fonts page.
  static final Map<String, FontsRegistryEntry> _entries = {};

  /// OrderedEntries only contains the fonts the user explicitly added to the app, either by downloading them from
  /// the google fonts page, or from a TTF file.
  static final List<FontsRegistryEntry> _orderedEntries = [];

  /// How many fonts are downloaded by the user
  static int get fontCount => _orderedEntries.length;

  /// How many fonts are downloaded or cached
  static int get size => _entries.length;

  /// The registry automatically saves its contents when modified. This cooldown prevents it from being saved
  /// Many times if it's modified many times in a row. It should only save when the last modification was `cooldown` ago
  static Duration cooldown = Duration(milliseconds: 500);
  static int _saveID = 0;

  static late File _config;

  static bool _init = false;

  /// Reads the registry. Must be done before it is used.
  ///
  /// The app isn't shown until this is done, so loading the fonts is left to [loadInstalled] and [loadPreview].
  static Future<void> init() async {
    if (_init) {
      throw Exception("Already initialized or initializing");
    }
    _init = true;

    _config = File("$dataDir/fonts.json");
    try {
      if (await _config.exists()) {
        final List<FontsRegistryEntry> data = jsonDecode(await _config.readAsString())
            .map<FontsRegistryEntry>((e) => FontsRegistryEntry.fromJson(e))
            .toList();
        for (final f in data) {
          _entries[f.family] = f;
          if (f.isInstalled) _orderedEntries.add(f);
        }
        return;
      }
    } catch (e, st) {
      debugPrint("Couldn't read FontsRegistry config");
      debugPrint(e.toString());
      debugPrintStack(stackTrace: st);
    }

    // Fall back to only the bundled fonts if config couldn't be read.
    for (final f in _bundledFonts) {
      _entries[f.family] = f;
      _orderedEntries.add(f);
    }
    enqueueSave();
  }

  /// Registers the fonts installed by the user to the engine, which already knows the bundled ones.
  ///
  /// Text using them is laid out again once they are loaded.
  static Future<void> loadInstalled() async {
    Stopwatch sw = Stopwatch()..start();
    // One after the other, to not block the app. The list can change meanwhile.
    for (final f in _orderedEntries.where((f) => f.type != FontType.bundled).toList()) {
      try {
        await _registerFontToEngine(f.family, f.fontFile!);
      } catch (e) {
        debugPrint("Couldn't load font ${f.family}: $e");
      }
    }
    debugPrint("[FontsRegistry] loaded installed fonts in ${sw.elapsedMilliseconds}ms");
    await _deleteUnusedPreviews();
  }

  /// Registers the preview of [family] to the engine, as "[family]-PREVIEW".
  ///
  /// Returns false if it has to be downloaded.
  static Future<bool> loadPreview(String family) async {
    final entry = _entries[family];
    if (entry?.previewFile == null) return false;
    if (entry!.isPreviewLoaded) return true;
    try {
      await _registerFontToEngine("$family-PREVIEW", entry.previewFile!);
    } on FileSystemException {
      // The cache has been deleted in between
      entry.previewFile = null;
      return false;
    }
    entry.isPreviewLoaded = true;
    return true;
  }

  /// Deletes the previews in the cache that no entry uses.
  static Future<void> _deleteUnusedPreviews() async {
    final used = {
      for (final f in _entries.values)
        if (f.previewFile != null) baseName(f.previewFile!),
    };
    await clearDirectory(
      Directory(fontsCacheDir),
      where: (entry) => entry.path.endsWith(".ttf") && !used.contains(baseName(entry.path)),
    );
  }

  static Future<void> _registerFontToEngine(String family, String path) async {
    final loader = FontLoader(family);
    loader.addFont(Future.value(ByteData.sublistView(await File(path).readAsBytes())));
    await loader.load();
  }

  static void reorder(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) {
      newIndex -= 1;
    }
    final item = _orderedEntries.removeAt(oldIndex);
    _orderedEntries.insert(newIndex, item);
    enqueueSave();
  }

  static double? sizeMultiplier(String fontName) {
    if (!_init) throw Exception("Fonts registry not initalized yet!");
    return _entries[fontName]?.sizeMultiplier;
  }

  static FontsRegistryEntry? get(String fontName) {
    if (!_init) throw Exception("Fonts registry not initalized yet!");
    return _entries[fontName];
  }

  static bool contains(String fontName) {
    if (!_init) throw Exception("Fonts registry not initalized yet!");

    return _entries.containsKey(fontName);
  }

  static void enqueueSave() {
    final saveIDCopy = ++_saveID;
    Future.delayed(cooldown, () {
// This ensures only the last called save actually saves
      if (_saveID == saveIDCopy) {
        save();
      }
    });
  }

  static Future<void> _pendingSave = Future.value();

  /// Saves the registry. Saves are written one after the other.
  static Future<void> save() {
    final save = _pendingSave.then((_) => _save());
    _pendingSave = save.catchError((Object e) => debugPrint("Couldn't save fonts registry: $e"));
    return save;
  }

  static Future<void> _save() async {
    Stopwatch sw = Stopwatch()..start();
    List data = [];

    data.addAll(_orderedEntries.map((e) => e.toJson()));
    data.addAll(_entries.values.where((f) => !f.isInstalled).map((e) => e.toJson()));

    await writeAtomically(_config, jsonEncode(data));
    debugPrint("Saved Fonts registry to ${_config.path} in ${sw.elapsedMilliseconds}ms");
  }

  /// Deletes a font from the registry, and its TTF files.
  /// Bundled fonts ship with the app and are copied again when added back.
  static Future<void> delete(String fontName) async {
    final entry = _entries.remove(fontName);
    if (entry == null) return;
    _orderedEntries.remove(entry);
    enqueueSave();
    for (final path in [entry.fontFile, entry.previewFile]) {
      if (path == null) continue;
      try {
        await File(path).delete();
      } on FileSystemException catch (e) {
        debugPrint("Couldn't delete $path: $e");
      }
    }
  }

  /// Make sure to call put again when the font is downloaded
  static void put(String fontName, FontsRegistryEntry entry) {
    if (!_init) throw Exception("Fonts registry not initalized yet!");
    _entries[fontName] = entry;
    if (entry.fontFile != null) {
      if (!_orderedEntries.contains(entry)) {
        _orderedEntries.add(entry);
      }
    }
    enqueueSave();
    return;
  }

  static int indexOf(String fontName) {
    return _orderedEntries.indexWhere((f) => f.family == fontName, 0);
  }

  static FontsRegistryEntry at(int i) {
    if (!_init) throw Exception("Fonts registry not initalized yet!");
    return _orderedEntries[i];
  }
}
