import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';

void main() {
  test('las mejoras están apagadas por defecto', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    for (final m in MejorasFlags.mejoras) {
      expect(MejorasFlags.isEnabled(prefs, m.clave), isFalse);
    }
  });

  test('setEnabled persiste el valor', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await MejorasFlags.setEnabled(prefs, MejorasFlags.tituloPorDefectoPersistente, true);
    expect(MejorasFlags.isEnabled(prefs, MejorasFlags.tituloPorDefectoPersistente), isTrue);
  });

  test('las claves registradas son únicas', () {
    final claves = MejorasFlags.mejoras.map((m) => m.clave).toSet();
    expect(claves.length, MejorasFlags.mejoras.length);
    expect(claves, contains(MejorasFlags.miniaturasResilientes));
  });
}
