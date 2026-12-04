import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/src/data/sticker_validator.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';

Uint8List webp(String tag, List<int> body) {
  final b = BytesBuilder();
  final chunk = BytesBuilder()
    ..add(tag.codeUnits)
    ..add((ByteData(4)..setUint32(0, body.length, Endian.little)).buffer.asUint8List())
    ..add(body);
  if (body.length.isOdd) chunk.addByte(0);
  b
    ..add('RIFF'.codeUnits)
    ..add((ByteData(4)..setUint32(0, 4 + chunk.length, Endian.little)).buffer.asUint8List())
    ..add('WEBP'.codeUnits)
    ..add(chunk.toBytes());
  return b.toBytes();
}

List<int> vp8(int w, int h) => [0, 0, 0, 0x9d, 0x01, 0x2a, w & 255, w >> 8, h & 255, h >> 8, 0, 0];
List<int> vp8l(int w, int h) {
  final bits = (w - 1) | (h - 1) << 14;
  return [0x2f, bits & 255, bits >> 8 & 255, bits >> 16 & 255, bits >> 24 & 255, 0];
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync("webp_test"));
  tearDown(() => dir.deleteSync(recursive: true));

  String ruta(Uint8List b) {
    final f = File("${dir.path}/s.webp")..writeAsBytesSync(b);
    return f.path;
  }

  test("lossy simple 512x512: regresión sin flag, válido con flag", () {
    final p = ruta(webp('VP8 ', vp8(512, 512)));
    expect(validateStickerFile(p, animated: false), contains("0x0"));
    expect(validateStickerFile(p, animated: false, leerCabeceraSimple: true), isNull);
  });

  test("lossless simple 512x512 válido con flag", () {
    final p = ruta(webp('VP8L', vp8l(512, 512)));
    expect(validateStickerFile(p, animated: false, leerCabeceraSimple: true), isNull);
  });

  test("VP8X 512x512 sigue válido con el flag apagado y encendido", () {
    // flags, 3 bytes reservados, ancho-1 y alto-1 en 24 bits little-endian (511 = 0x01FF).
    final p = ruta(webp('VP8X', [0, 0, 0, 0, 0xff, 0x01, 0, 0xff, 0x01, 0]));
    expect(validateStickerFile(p, animated: false), isNull);
    expect(validateStickerFile(p, animated: false, leerCabeceraSimple: true), isNull);
  });

  test("tamaño incorrecto sigue rechazado", () {
    final p = ruta(webp('VP8 ', vp8(100, 100)));
    expect(validateStickerFile(p, animated: false, leerCabeceraSimple: true), contains("100x100"));
  });

  test("no WebP o truncado no lanza", () {
    expect(dimensionesWebp(Uint8List.fromList([1, 2, 3])), isNull);
    expect(dimensionesWebp(webp('VP8 ', [0, 0])), isNull);
  });

  test("flag apagado por defecto", () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    expect(MejorasFlags.isEnabled(prefs, MejorasFlags.validarWebpSinTransparencia), isFalse);
    expect(MejorasFlags.mejoras.any((m) => m.clave == MejorasFlags.validarWebpSinTransparencia), isTrue);
  });
}
