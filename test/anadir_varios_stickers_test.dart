import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/src/mejoras/anadir_varios_stickers.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';

void main() {
  test('recortarSeleccion', () {
    expect(recortarSeleccion(['a', 'b', 'c'], 2).aceptados, ['a', 'b']);
    expect(recortarSeleccion(['a', 'b', 'c'], 2).omitidos, 1);
    expect(recortarSeleccion(['a'], 0).aceptados, isEmpty);
    expect(recortarSeleccion([], 5).omitidos, 0);
    expect(plazasLibres(28), 2);
    expect(plazasLibres(30), 0);
  });

  test('procesarLote añade en orden y para al llenarse', () async {
    final vistos = <String>[];
    var n = 28;
    final r = await procesarLote(
      rutas: ['a', 'b', 'c'],
      plazas: () => 30 - n,
      anadir: (x) async {
        vistos.add(x);
        n++;
        return true;
      },
      continuarTrasFallo: (_) async => true,
    );
    expect(vistos, ['a', 'b']);
    expect(r.anadidos, 2);
  });

  test('fallo: pregunta y respeta la respuesta', () async {
    var preguntas = 0;
    final r = await procesarLote(
      rutas: ['a', 'b', 'c'],
      plazas: () => 10,
      anadir: (x) async => x != 'a',
      continuarTrasFallo: (rest) async {
        preguntas++;
        expect(rest, 2);
        return true;
      },
    );
    expect((r.anadidos, r.saltados, preguntas), (2, 1, 1));
    final p = await procesarLote(
      rutas: ['a', 'b'],
      plazas: () => 10,
      anadir: (_) async => false,
      continuarTrasFallo: (_) async => false,
    );
    expect(p.parado, isTrue);
    expect(p.anadidos, 0);
    var q = 0;
    await procesarLote(
      rutas: ['a'],
      plazas: () => 10,
      anadir: (_) async => false,
      continuarTrasFallo: (_) async {
        q++;
        return true;
      },
    );
    expect(q, 0);
  });

  test('flag registrado y apagado', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    expect(MejorasFlags.mejoras.any((m) => m.clave == MejorasFlags.anadirVariosStickers), isTrue);
    expect(MejorasFlags.isEnabled(prefs, MejorasFlags.anadirVariosStickers), isFalse);
  });
}
