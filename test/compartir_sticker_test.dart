import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/src/dialogs/edit_sticker_dialog.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';

void main() {
  test('la mejora está registrada', () {
    expect(MejorasFlags.mejoras.map((m) => m.clave), contains(MejorasFlags.compartirSticker));
  });

  test('tipo MIME según extensión', () {
    expect(mimeTypeSticker("/a/b/s.webp"), "image/webp");
    expect(mimeTypeSticker("/a/b/s.PNG"), "image/png");
    expect(mimeTypeSticker("x.jpeg"), "image/jpeg");
    expect(mimeTypeSticker("x.gif"), "image/gif");
    expect(mimeTypeSticker("sin_extension"), "image/webp");
  });
}
