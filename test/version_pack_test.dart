import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/constants.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';

void main() {
  late Directory dir;
  late StickerPack pack;

  setUp(() {
    dir = Directory.systemTemp.createTempSync("packs_test");
    packsDir = dir.path;
    pack = StickerPack("t", "a", "id1", [], "1", false);
    packs = [pack];
  });
  tearDown(() => dir.deleteSync(recursive: true));

  String versionEnDisco() => (jsonDecode(File("${dir.path}/packs.json").readAsStringSync()) as List).first["imageDataVersion"];

  test('con el flag activo la versión nueva llega al disco', () async {
    SharedPreferences.setMockInitialValues({"${MejorasFlags.prefijo}${MejorasFlags.versionPackPersistente}": true});
    pack.imageDataVersion = "2"; // lo que hace onEdit tras guardar
    await pack.persistirVersion();
    expect(versionEnDisco(), "2");
  });

  test('con el flag apagado no escribe nada', () async {
    SharedPreferences.setMockInitialValues({});
    pack.imageDataVersion = "2";
    await pack.persistirVersion();
    expect(File("${dir.path}/packs.json").existsSync(), isFalse);
  });
}
