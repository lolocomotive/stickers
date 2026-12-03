import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/mejoras/deshacer_borrado_pack.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';

StickerPack _p(String id) => StickerPack(id, "a", id, [], "1", false);

void main() {
  test('la mejora está registrada', () {
    expect(MejorasFlags.mejoras.map((m) => m.clave), contains(MejorasFlags.deshacerBorradoPack));
  });

  test('quitar y restaurar conserva la posición', () {
    final a = _p("a"), b = _p("b"), c = _p("c");
    final l = [a, b, c];
    final i = quitarPack(l, b);
    expect(i, 1);
    expect(l, [a, c]);
    restaurarPack(l, b, i);
    expect(l, [a, b, c]);
  });

  test('restaurar con lista más corta lo añade al final y no duplica', () {
    final a = _p("a"), b = _p("b");
    final l = [a];
    restaurarPack(l, b, 5);
    expect(l, [a, b]);
    restaurarPack(l, b, 0);
    expect(l.length, 2);
  });
}
