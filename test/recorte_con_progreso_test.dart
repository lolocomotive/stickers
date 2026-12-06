import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/src/mejoras/ejecutor_unico.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';

void main() {
  test('ignora la segunda llamada mientras hay una en marcha', () async {
    final e = EjecutorUnico();
    final c = Completer<void>();
    var n = 0;
    final a = e.ejecutar(() async {
      n++;
      await c.future;
    });
    expect(e.ocupado, isTrue);
    expect(await e.ejecutar(() async => n++), isFalse);
    c.complete();
    expect(await a, isTrue);
    expect(n, 1);
    expect(await e.ejecutar(() async => n++), isTrue);
    expect(n, 2);
  });

  test('libera el estado si la tarea falla', () async {
    final e = EjecutorUnico();
    await expectLater(e.ejecutar(() async => throw Exception('x')), throwsException);
    expect(e.ocupado, isFalse);
  });

  test('flag registrado y apagado por defecto', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    expect(MejorasFlags.mejoras.any((m) => m.clave == MejorasFlags.recorteConProgreso), isTrue);
    expect(MejorasFlags.isEnabled(prefs, MejorasFlags.recorteConProgreso), isFalse);
    await MejorasFlags.setEnabled(prefs, MejorasFlags.recorteConProgreso, true);
    expect(MejorasFlags.isEnabled(prefs, MejorasFlags.recorteConProgreso), isTrue);
  });
}
