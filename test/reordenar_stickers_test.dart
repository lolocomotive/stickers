import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/src/dialogs/edit_sticker_dialog.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';

void main() {
  test('la mejora está registrada', () {
    expect(MejorasFlags.mejoras.map((m) => m.clave), contains(MejorasFlags.reordenarStickers));
  });

  test('mueve un elemento adelante y atrás', () {
    final l = [1, 2, 3, 4];
    expect(moverSticker(l, 0, 2), isTrue);
    expect(l, [2, 3, 1, 4]);
    expect(moverSticker(l, 3, 0), isTrue);
    expect(l, [4, 2, 3, 1]);
  });

  test('rechaza índices fuera de rango sin modificar', () {
    final l = [1, 2];
    expect(moverSticker(l, 0, 2), isFalse);
    expect(moverSticker(l, -1, 0), isFalse);
    expect(l, [1, 2]);
  });
}
