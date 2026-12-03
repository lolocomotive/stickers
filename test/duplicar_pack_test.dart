import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync("dup_pack"));
  tearDown(() => dir.deleteSync(recursive: true));

  test('la mejora está registrada', () {
    expect(MejorasFlags.mejoras.map((m) => m.clave), contains(MejorasFlags.duplicarPackFlag));
  });

  test('copia ficheros y datos sin compartir nada con el original', () async {
    final a = File("${dir.path}/a.webp")..writeAsStringSync("A");
    final t = File("${dir.path}/t.png")..writeAsStringSync("T");
    final orig = StickerPack("Mi pack", "yo", "orig", [Sticker(a.path, ["😀"])], "7", false, trayIcon: t.path);
    final copia = await duplicarPack(orig, dir.path);
    expect(copia.id, isNot("orig"));
    expect(copia.title, "Mi pack (copia)");
    expect(copia.imageDataVersion, "1");
    expect(copia.stickers.single.source, isNot(a.path));
    expect(File(copia.stickers.single.source).readAsStringSync(), "A");
    expect(File(copia.trayIcon!).readAsStringSync(), "T");
    copia.stickers.single.emojis.add("😎");
    expect(orig.stickers.single.emojis, ["😀"]);
    a.deleteSync();
    expect(File(copia.stickers.single.source).existsSync(), isTrue);
  });
}
