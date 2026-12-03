import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/mejoras/copiar_sticker_a_pack.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';

StickerPack pack(String id, {bool animated = false, int n = 0}) => StickerPack(
    id, "a", id, List.generate(n, (i) => Sticker("x$i", ["😀"])), "1", animated);

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync("copiar"));
  tearDown(() => dir.deleteSync(recursive: true));

  test('registrada', () {
    expect(MejorasFlags.mejoras.map((m) => m.clave), contains(MejorasFlags.copiarStickerAPack));
  });

  test('destinos: excluye origen, otro tipo y llenos', () {
    final o = pack("o");
    final ok = pack("ok", n: 5);
    final todos = [o, pack("an", animated: true), pack("lleno", n: 30), ok];
    expect(packsDestinoParaCopia(todos, o), [ok]);
  });

  test('copia fichero y emojis sin tocar el original', () async {
    final f = File("${dir.path}/a.webp")..writeAsStringSync("A");
    final s = Sticker(f.path, ["😀"]);
    final d = pack("d");
    final n = await copiarStickerAPack(s, d, dir.path);
    expect(n, isNotNull);
    expect(d.stickers, [n]);
    expect(File(n!.source).readAsStringSync(), "A");
    n.emojis.add("😎");
    expect(s.emojis, ["😀"]);
    final m = await copiarStickerAPack(s, d, dir.path);
    expect(m!.source, isNot(n.source));
    expect(f.existsSync(), isTrue);
  });

  test('null si falta el fichero o el destino está lleno', () async {
    expect(await copiarStickerAPack(Sticker("${dir.path}/no.webp", ["😀"]), pack("d"), dir.path), isNull);
    final f = File("${dir.path}/a.webp")..writeAsStringSync("A");
    final lleno = pack("l", n: 30);
    expect(await copiarStickerAPack(Sticker(f.path, ["😀"]), lleno, dir.path), isNull);
    expect(lleno.stickers.length, 30);
  });
}
