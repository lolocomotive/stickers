import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/data/storage.dart';
import 'package:stickers/src/globals.dart';

/// Small versions of the animated stickers, played instead of them in lists.
///
/// Decoding them is several times faster, especially on devices with a low
/// resolution. They are created in the background, starting with the stickers being shown.
abstract final class StickerPreviews {
  static const _methodChannel = MethodChannel('de.loicezt.stickers/methods');

  /// Side length in pixels, about that of the stickers on the page of a pack.
  ///
  /// Uses the display, as the view has no pixel ratio yet when the app starts on a locked screen.
  static final size = (120 * PlatformDispatcher.instance.displays.first.devicePixelRatio).round().clamp(160, 320);

  /// Names of the existing previews.
  static final _ready = <String>{};

  /// Names of the stickers without preview, because they aren't animated or it couldn't be created.
  static final _unavailable = <String>{};

  static final _requests = <String, Completer<File?>>{};

  /// Names of the stickers whose preview wasn't requested yet, see [createAll].
  static final _later = Queue<String>();

  /// Names of the stickers whose preview is being created.
  static final _creating = <String>{};
  static const _maxCreating = 3;

  /// Finds the existing previews. Must be done before the others are used.
  static Future<void> load() async {
    try {
      await for (final entry in Directory(previewsDir).list(recursive: true)) {
        if (entry is! File) continue;
        if (entry.path.endsWith(".webp")) {
          _ready.add(relativePath(entry.path, previewsDir));
        } else {
          // Left behind when the app was closed while creating it.
          await entry.delete();
        }
      }
    } catch (e) {
      debugPrint("Couldn't list previews: $e");
    }
  }

  static File _file(String name) => File("$previewsDir/$name");

  /// The preview of the sticker at [source], or null if there is none yet.
  static File? of(String source) {
    final name = relativePath(source, packsDir);
    return _ready.contains(name) ? _file(name) : null;
  }

  /// Creates the preview of the sticker at [source] unless it exists.
  ///
  /// Returns null if it has none, as for stickers that aren't animated.
  static Future<File?> create(String source) {
    final name = relativePath(source, packsDir);
    if (_ready.contains(name)) return SynchronousFuture(_file(name));
    if (_unavailable.contains(name) || isAbsolutePath(name)) return SynchronousFuture(null);
    // Moved to the end when requested again.
    final request = _requests.remove(name) ?? Completer();
    _requests[name] = request;
    _createNext();
    return request.future;
  }

  /// Creates the missing previews of the stickers in [packs], while none is being requested.
  static void createAll(Iterable<StickerPack> packs) {
    // They are only needed to play.
    if (!settings.animateStickers.value) return;
    for (final pack in packs.where((pack) => pack.animated)) {
      _later.addAll([for (final sticker in pack.stickers) relativePath(sticker.source, packsDir)]);
    }
    _createNext();
  }

  /// The next preview to create, if there is one and it can be created now.
  static String? _next() {
    // The others are created once they are needed again.
    if (_creating.length == _maxCreating || !settings.animateStickers.value) return null;
    // The last requested ones are the most likely to still be shown.
    final requested = _requests.keys.where((name) => !_creating.contains(name)).lastOrNull;
    if (requested != null) return requested;
    // One at a time, as more would slow down scrolling.
    while (_creating.isEmpty && _later.isNotEmpty) {
      final name = _later.removeFirst();
      if (_ready.contains(name) || _unavailable.contains(name)) continue;
      _requests[name] = Completer();
      return name;
    }
    return null;
  }

  static Future<void> _createNext() async {
    final name = _next();
    if (name == null) return;
    _creating.add(name);
    final request = _requests[name]!;
    var created = false;
    try {
      created =
          await _methodChannel.invokeMethod<bool>('createPreview', {
            'source': "$packsDir/$name",
            'target': _file(name).path,
            'size': size,
          }) ??
          false;
    } catch (e) {
      debugPrint("Couldn't create the preview of $name: $e");
    }
    // Otherwise the sticker was removed meanwhile, so the preview may be of the previous file.
    final isValid = _requests[name] == request;
    if (isValid) {
      _requests.remove(name);
      (created ? _ready : _unavailable).add(name);
    } else if (created) {
      await _delete(name);
    }
    _creating.remove(name);
    request.complete(isValid && created ? _file(name) : null);
    _createNext();
  }

  /// Deletes the preview of the sticker at [source]. Must be called when the sticker is deleted or overwritten.
  static Future<void> remove(String source) => _remove(relativePath(source, packsDir));

  static Future<void> _remove(String name) async {
    _later.remove(name);
    final request = _requests.remove(name);
    if (!_creating.contains(name)) request?.complete(null);
    _unavailable.remove(name);
    if (_ready.remove(name)) await _delete(name);
  }

  static Future<void> _delete(String name) async {
    final file = _file(name);
    try {
      await file.delete();
    } catch (e) {
      debugPrint("Couldn't delete preview $name: $e");
    }
  }

  /// Deletes the previews of stickers that aren't in [packs], including those still being created.
  static Future<void> retain(List<StickerPack> packs) async {
    final used = {
      for (final pack in packs) ...[
        for (final sticker in pack.stickers) relativePath(sticker.source, packsDir),
        if (pack.trayIcon != null) relativePath(pack.trayIcon!, packsDir),
      ],
    };
    for (final name in {..._ready, ..._unavailable, ..._requests.keys, ..._later}.difference(used)) {
      await _remove(name);
    }
    final directories = {for (final pack in packs) baseName(pack.directory)};
    await clearDirectory(Directory(previewsDir), where: (entry) => !directories.contains(baseName(entry.path)));
  }

  /// Whether the sticker at [file] is animated, according to the header of the WebP image.
  static bool isAnimated(File file) {
    if (of(file.path) != null) return true;
    try {
      final reader = file.openSync();
      try {
        final header = reader.readSync(21);
        return header.length == 21 && latin1.decode(header.sublist(12, 16)) == 'VP8X' && header[20] & 2 != 0;
      } finally {
        reader.closeSync();
      }
    } on FileSystemException {
      return false;
    }
  }
}
