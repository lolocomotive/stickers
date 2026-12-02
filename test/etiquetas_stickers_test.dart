import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';
import 'package:stickers/src/pages/sticker_pack_page.dart';

void main() {
  test('etiquetas de stickers', () {
    expect(etiquetaSticker(0, 5), contains("Sticker 1 de 5"));
    expect(etiquetaAnadirSticker(3), contains("3 de 30"));
    expect(etiquetaAnadirSticker(30), contains("no disponible"));
  });

  test('la mejora está registrada', () {
    expect(MejorasFlags.mejoras.map((m) => m.clave), contains(MejorasFlags.etiquetasStickersAccesibles));
  });
}
