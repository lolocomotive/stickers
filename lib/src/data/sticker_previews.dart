import 'dart:async';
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
/// resolution. They are created the first time a sticker is shown.
abstract final class StickerPreviews {
  static const _methodChannel = MethodChannel('de.loicezt.stickers/methods');

  /// Side length in pixels, about that of the stickers on the page of a pack.
  static final size = (120 * PlatformDispatcher.instance.views.first.devicePixelRatio).round().clamp(160, 320);

  /// Names of the existing previews.
  static final _ready = <String>{};

  /// Names of the stickers without preview, because they aren't animated or it couldn't be created.
  static final _unavailable = <String>{};

  static final _requests = <String, Completer<File?>>{};
  static bool _creating = false;

  /// The request whose preview is being created.
  static Completer<File?>? _current;

  /// Finds the existing previews. Must be done before the others are used.
  static Future<void> load() async {
    try {
      await for (final entry in Directory(previewsDir).list(recursive: true)) {
        if (entry is File && entry.path.endsWith(".webp")) _ready.add(relativePath(entry.path, previewsDir));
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

  static Future<void> _createNext() async {
    if (_creating) return;
    _creating = true;
    while (_requests.isNotEmpty) {
      // The last requested ones are the most likely to still be shown.
      final name = _requests.keys.last;
      final request = _current = _requests[name]!;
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
      if (_requests[name] != request) {
        // Removed meanwhile, so the preview may be of the previous file.
        if (created && !_ready.contains(name)) await _delete(name);
        request.complete(null);
        continue;
      }
      _requests.remove(name);
      (created ? _ready : _unavailable).add(name);
      request.complete(created ? _file(name) : null);
    }
    _current = null;
    _creating = false;
  }

  /// Deletes the preview of the sticker at [source]. Must be called when the sticker is deleted or overwritten.
  static Future<void> remove(String source) async {
    final name = relativePath(source, packsDir);
    final request = _requests.remove(name);
    if (request != _current) request?.complete(null);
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

  /// Deletes the previews of stickers that aren't in [packs].
  static Future<void> retain(List<StickerPack> packs) async {
    final used = {
      for (final pack in packs) ...[
        for (final sticker in pack.stickers) relativePath(sticker.source, packsDir),
        if (pack.trayIcon != null) relativePath(pack.trayIcon!, packsDir),
      ],
    };
    for (final name in _ready.difference(used)) {
      _ready.remove(name);
      await _delete(name);
    }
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
