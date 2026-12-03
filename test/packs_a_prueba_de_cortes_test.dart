import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';

void main() {
  late Directory dir;
  late File f;
  setUp(() {
    dir = Directory.systemTemp.createTempSync("packs_cortes");
    f = File("${dir.path}/packs.json");
  });
  tearDown(() => dir.deleteSync(recursive: true));

  String json(String id) => jsonEncode([StickerPack("t", "a", id, [], "1", false).toJson()]);

  test('la mejora está registrada', () {
    expect(MejorasFlags.mejoras.map((m) => m.clave), contains(MejorasFlags.packsAPruebaDeCortes));
  });

  test('escribe y deja copia de la versión anterior', () async {
    await escribirPacksSeguro(f, json("a"));
    await escribirPacksSeguro(f, json("b"));
    expect((await leerPacksSeguro(f)).single.id, "b");
    expect((await leerPacksSeguro(File("${f.path}.bak"))).single.id, "a");
    expect(File("${f.path}.tmp").existsSync(), isFalse);
  });

  test('si el fichero está corrupto recupera la copia', () async {
    await escribirPacksSeguro(f, json("a"));
    await escribirPacksSeguro(f, json("b"));
    await f.writeAsString('[{"title": "cortado');
    expect((await leerPacksSeguro(f)).single.id, "a");
    expect(File("${f.path}.corrupt").existsSync(), isTrue);
  });

  test('sin copia devuelve lista vacía y aparta el corrupto', () async {
    await f.writeAsString('[{"title');
    expect(await leerPacksSeguro(f), isEmpty);
    expect(File("${f.path}.corrupt").existsSync(), isTrue);
  });
}
