import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_archive/flutter_archive.dart';

import 'log.dart';

enum MediaKind { image, gif, video, sound, pack }

/// The files given to the app. Some are damaged.
class Media {
  Media(this._source, this._random);

  /// Holds the files of fuzz/media.
  final Directory _source;

  /// Where the files are copied to, as the app may delete them.
  late final Directory output;
  final Random _random;

  late final Directory _exported = Directory("${_source.path}/exported");
  int _count = 0;

  static const _extensions = {
    MediaKind.image: ["png", "jpg", "bmp", "webp"],
    MediaKind.gif: ["gif"],
    MediaKind.video: ["mp4", "webm"],
    MediaKind.sound: ["mp3", "ogg", "wav"],
  };

  T _choose<T>(List<T> list) => list[_random.nextInt(list.length)];

  String _newPath(String name) =>
      "${(Directory("${output.path}/${_count++}")..createSync(recursive: true)).path}/$name";

  List<String> _files(MediaKind kind) {
    final extensions = _extensions[kind]!;
    return [
      for (final file in _source.listSync().whereType<File>())
        if (extensions.contains(file.path.split(".").last)) file.path,
    ]..sort(); // The order must only depend on the seed.
  }

  /// Like [pick], but sometimes null, as if the user went back.
  Future<String?> pickMaybe(List<MediaKind> kinds) async {
    final kind = _choose(kinds);
    if (_random.nextInt(10) == 0) {
      log("picked nothing");
      return null;
    }
    return pick(kind);
  }

  /// Returns the path of a new file.
  Future<String> pick(MediaKind kind) async {
    final source = kind == MediaKind.pack ? await _createPack() : _choose(_files(kind));
    final name = source.split("/").last;
    final bytes = await File(source).readAsBytes();
    var target = name;
    var description = "";
    switch (_random.nextInt(10)) {
      case 0 || 1 || 2:
        final (damaged, how) = _damage(bytes);
        description = " ($how)";
        final path = _newPath(target);
        await File(path).writeAsBytes(damaged);
        log("picked $name$description");
        return path;
      case 3:
        // The extension is often wrong, and names can contain anything.
        target = _choose([
          "$name.${_choose(["png", "gif", "mp4", "zip", "wastickers"])}",
          "名前 %20 '#?.$name",
          "noextension",
        ]);
        description = " as $target";
    }
    final path = _newPath(target);
    await File(path).writeAsBytes(bytes);
    log("picked $name$description");
    return path;
  }

  (Uint8List, String) _damage(Uint8List original) {
    final bytes = Uint8List.fromList(original);
    if (bytes.isEmpty) return (bytes, "empty");
    switch (_random.nextInt(5)) {
      case 0:
        return (Uint8List(0), "emptied");
      case 1:
        final length = _random.nextInt(bytes.length);
        return (bytes.sublist(0, length), "cut to $length bytes");
      case 2:
        // Headers are the most interesting.
        final count = 1 + _random.nextInt(4);
        for (var i = 0; i < count; i++) {
          bytes[_random.nextInt(min(bytes.length, 64))] = _choose([0, 1, 127, 128, 255, _random.nextInt(256)]);
        }
        return (bytes, "$count bytes of the header changed");
      case 3:
        final count = 1 + _random.nextInt(50);
        for (var i = 0; i < count; i++) {
          bytes[_random.nextInt(bytes.length)] = _random.nextInt(256);
        }
        return (bytes, "$count bytes changed");
      default:
        final start = _random.nextInt(bytes.length);
        final end = start + _random.nextInt(bytes.length - start);
        bytes.fillRange(start, end, 0);
        return (bytes, "bytes $start to $end cleared");
    }
  }

  Future<void> keepExported(String path) async {
    if (!path.endsWith(".zip")) return;
    _exported.createSync(recursive: true);
    if (File(path).lengthSync() == 0) throw StateError("The app exported an empty file");
    // The last few are enough. Moved into place once complete, as the app can be stopped at any time.
    final copy = await File(path).copy("${_exported.path}/unfinished");
    await copy.rename("${_exported.path}/${_count++ % 5}.zip");
  }

  /// Creates a file with a pack, whose metadata may be invalid.
  Future<String> _createPack() async {
    final dir = Directory("${_source.path}/pack_${_count++}")..createSync(recursive: true);
    try {
      // Files written just before the emulator stopped can be empty.
      final exported = [
        if (_exported.existsSync())
          for (final file in _exported.listSync().whereType<File>())
            if (file.path.endsWith(".zip") && file.lengthSync() > 0) file,
      ];
      var extension = "zip";
      if (exported.isNotEmpty && _random.nextBool()) {
        exported.sort((a, b) => a.path.compareTo(b.path));
        await ZipFile.extractToDirectory(zipFile: _choose(exported), destinationDir: dir);
      } else {
        extension = _choose(["zip", "wastickers", "stickify"]);
        _writePack(dir.path, extension);
      }
      if (_random.nextInt(2) == 0) {
        for (final file in dir.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith(".json"))) {
          file.writeAsStringSync(jsonEncode(_mutate(jsonDecode(file.readAsStringSync()))));
        }
        log("changed the metadata of the next pack");
      }
      final zip = File(_newPath("pack.$extension"));
      await ZipFile.createFromDirectory(sourceDir: dir, zipFile: zip);
      return zip.path;
    } finally {
      dir.deleteSync(recursive: true);
    }
  }

  void _writePack(String dir, String extension) {
    final animated = _random.nextBool();
    final images = animated ? ["animated.webp", "small.webp"] : ["still.webp", "landscape.png"];
    final count = _choose([0, 1, 3, 3, 3, 30, 31]);
    void copy(String name, String target) {
      File("$dir/$target").parent.createSync(recursive: true);
      final bytes = File("${_source.path}/$name").readAsBytesSync();
      File("$dir/$target").writeAsBytesSync(_random.nextInt(15) == 0 ? _damage(bytes).$1 : bytes);
    }

    void json(String path, Object content) => File("$dir/$path")
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(content));

    switch (extension) {
      case "wastickers":
        for (var i = 0; i < count; i++) {
          copy(_choose(images), "$i.webp");
        }
        copy("landscape.png", "tray.png");
        File("$dir/title.txt").writeAsStringSync(_choose(nastyTexts));
        if (_random.nextInt(8) > 0) File("$dir/author.txt").writeAsStringSync("Fuzzer\n");
      case "stickify":
        for (var i = 0; i < count; i++) {
          copy(_choose(images), "export/$i.webp");
        }
        copy("landscape.png", "export/tray.png");
        json("export/contents.json", {
          "sticker_packs": [
            {
              "identifier": "stickify_$_count",
              "name": "Stickify",
              "publisher": "Fuzzer",
              "tray_image_file": "tray.png",
              "image_data_version": "1",
              "animated_sticker_pack": animated,
              "stickers": [
                for (var i = 0; i < count; i++)
                  {
                    "image_file": "$i.webp",
                    "emojis": i.isEven ? ["😀"] : [],
                  },
              ],
            },
          ],
        });
      default:
        for (var i = 0; i < count; i++) {
          copy(_choose(images), "$i.webp");
          if (i > 2) continue;
          copy(animated ? "animated.webp" : "landscape.png", "$i/background.${animated ? "webp" : "png"}");
          json("$i.json", {
            "background": "$i/background.${animated ? "webp" : "png"}",
            "layers": [
              {
                "type": "text",
                "text": _choose(nastyTexts),
                "transform": [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 10, 10, 0, 1],
                "fontSize": 40,
                "textColor": 0xFFFF0000,
                "fontName": "Lobster",
                "outlineColor": 0xFF000000,
                "outlineWidth": 3,
                "background": 0,
              },
              {
                "type": "draw",
                "strokes": [
                  {
                    "color": 0xFF00FF00,
                    "width": 8,
                    "points": [
                      for (var j = 0; j < 20; j++) {"x": j * 10, "y": j * j},
                    ],
                  },
                ],
              },
            ],
          });
        }
        json("pack.json", {
          "id": "pack_$_count",
          "title": "Fuzz $_count",
          "author": "Fuzzer",
          "imageDataVersion": "1",
          "animated": animated,
          "stickers": [
            for (var i = 0; i < count; i++)
              {
                "source": "$i.webp",
                "emojis": ["😀"],
                "editorData": i > 2 ? null : "$i.json",
                "sound": null,
              },
          ],
          "fonts": [],
          "trayIcon": null,
        });
    }
  }

  /// Replaces a few of the values in [json].
  Object? _mutate(Object? json) {
    if (_random.nextInt(40) == 0) {
      return _choose<Object?>([
        null,
        -1,
        0,
        1e300,
        1 << 40,
        "",
        "../../x",
        _choose(nastyTexts),
        true,
        [],
        {},
        [null],
      ]);
    }
    return switch (json) {
      List() => [
        for (final value in json)
          if (_random.nextInt(60) > 0) _mutate(value),
      ],
      Map() => {
        for (final MapEntry(:key, :value) in json.entries)
          if (_random.nextInt(60) > 0) key: _mutate(value),
      },
      _ => json,
    };
  }
}

final nastyTexts = [
  "Hello",
  "",
  " ",
  "\n\n",
  "👨‍👩‍👧‍👦🏳️‍🌈❤️",
  "مرحبا بالعالم",
  "Z̸̡͎͍a̷l̵g̶o̸",
  "a/b\\c:*?\"<>|",
  "../../etc",
  "😀" * 60,
  "long " * 200,
  "\u0000\u200b\ufeff",
];
