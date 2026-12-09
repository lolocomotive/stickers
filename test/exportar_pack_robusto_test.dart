import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/mejoras/exportar_pack_robusto.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';

void main() {
  final pack = StickerPack("t", "a", "id", [], "1", false);

  test('limpia carpetas y zips viejos y conserva el indicado', () async {
    final d = await Directory.systemTemp.createTemp('exp');
    await Directory('${d.path}/pack_1').create();
    await File('${d.path}/pack_1/0.webp').writeAsString('x');
    await File('${d.path}/viejo.zip').writeAsString('x');
    final nuevo = File('${d.path}/nuevo.zip')..writeAsStringSync('x');
    await limpiarExportaciones(d, conservarZip: nuevo);
    expect(Directory('${d.path}/pack_1').existsSync(), false);
    expect(File('${d.path}/viejo.zip').existsSync(), false);
    expect(nuevo.existsSync(), true);
    await d.delete(recursive: true);
  });

  test('no falla si el directorio no existe', () async {
    await limpiarExportaciones(Directory('/no/existe/xyz'));
  });

  test('devuelve el error y null si va bien', () async {
    expect(await exportarPackSeguro(pack, exportador: (_) async => throw Exception('boom')), contains('boom'));
    expect(await exportarPackSeguro(pack, exportador: (_) async {}), isNull);
  });

  test('ignora llamadas concurrentes', () async {
    var n = 0;
    final c = Completer<void>();
    final a = exportarPackSeguro(pack, exportador: (_) async {
      n++;
      await c.future;
    });
    await exportarPackSeguro(pack, exportador: (_) async => n++);
    c.complete();
    await a;
    expect(n, 1);
  });

  test('flag apagado por defecto', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    expect(MejorasFlags.isEnabled(prefs, MejorasFlags.exportarPackRobusto), false);
    expect(MejorasFlags.mejoras.any((m) => m.clave == MejorasFlags.exportarPackRobusto), true);
  });
}
