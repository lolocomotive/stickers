import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/src/widgets/sticker_pack_preview_card.dart';

void main() {
  test('resumenStickers', () {
    expect(resumenStickers(0), "Sin stickers · faltan 3 para WhatsApp");
    expect(resumenStickers(1), "1 sticker · faltan 2 para WhatsApp");
    expect(resumenStickers(2), "2 stickers · faltan 1 para WhatsApp");
    expect(resumenStickers(3), "3 stickers de 30");
    expect(resumenStickers(30), "30 stickers · pack completo");
  });
}
