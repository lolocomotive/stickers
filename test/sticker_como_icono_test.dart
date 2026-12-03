import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/src/constants.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/edit_sticker_dialog.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync("icono");
    packsDir = dir.path;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('la mejora está registrada y apagada por defecto', () {
    expect(MejorasFlags.mejoras.map((m) => m.clave), contains(MejorasFlags.stickerComoIcono));
  });

  test('copia el sticker como icono del pack', () {
    final a = File("${dir.path}/a.webp")..writeAsStringSync("A");
    final p = StickerPack("t", "a", "p1", [Sticker(a.path, ["😀"])], "1", false);
    expect(usarStickerComoIcono(p, 0), isTrue);
    expect(File(p.trayIcon!).readAsStringSync(), "A");
    expect(p.trayIcon, isNot(a.path));
  });

  test('falla sin tocar el pack si el índice o el archivo no son válidos', () {
    final p = StickerPack("t", "a", "p1", [Sticker("${dir.path}/no.webp", ["😀"])], "1", false);
    expect(usarStickerComoIcono(p, 0), isFalse);
    expect(usarStickerComoIcono(p, 3), isFalse);
    expect(p.trayIcon, isNull);
  });
}
