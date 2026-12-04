import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_editor/image_editor.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/constants.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';
import 'package:stickers/src/mejoras/recorte_sin_perdidas.dart';

void main() {
  test('flag registrado', () {
    expect(MejorasFlags.mejoras.any((m) => m.clave == MejorasFlags.recorteSinPerdidas), isTrue);
  });

  test('formato y extensión del intermedio', () {
    expect(formatoIntermedioRecorte(false).toJson()['format'], const OutputFormat.webp_lossy().toJson()['format']);
    expect(formatoIntermedioRecorte(false).quality, 50);
    expect(formatoIntermedioRecorte(true).toJson()['format'], const OutputFormat.png().toJson()['format']);
    expect(extensionIntermedioRecorte(false), "webp");
    expect(extensionIntermedioRecorte(true), "png");
  });

  test('saveTemp respeta la extensión', () async {
    final dir = Directory.systemTemp.createTempSync("tmp_rec");
    mediaCacheDir = dir.path;
    final a = await saveTemp(Uint8List.fromList([1, 2]));
    final b = await saveTemp(Uint8List.fromList([1, 2]), extension: "png");
    expect(a.path.endsWith(".tmp.webp"), isTrue);
    expect(b.path.endsWith(".tmp.png"), isTrue);
    dir.deleteSync(recursive: true);
  });
}
