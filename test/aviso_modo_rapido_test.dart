import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/src/mejoras/aviso_modo_rapido.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';

void main() {
  test('registrada', () {
    expect(MejorasFlags.mejoras.map((m) => m.clave), contains(MejorasFlags.avisoModoRapidoPackIncompleto));
  });
  test('sin aviso con 0, 3 o 30', () {
    for (final n in [0, 3, 30]) {
      expect(avisoPackIncompleto(n), isNull);
    }
  });
  test('indica cuántos faltan', () {
    expect(avisoPackIncompleto(1), contains("1 de 3"));
    expect(avisoPackIncompleto(1), contains("2 más"));
    expect(avisoPackIncompleto(2), contains("1 más"));
  });
}
