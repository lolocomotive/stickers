import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/dialogs/edit_sticker_dialog.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';

void main() {
  test('la mejora está registrada', () {
    expect(MejorasFlags.mejoras.map((m) => m.clave), contains(MejorasFlags.confirmarBorradoSticker));
  });

  Future<bool?> abrir(WidgetTester t, String boton) async {
    bool? res;
    await t.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (c) => TextButton(
          onPressed: () async => res = await showDialog<bool>(
              context: c, builder: (_) => const ConfirmarBorradoStickerDialog()),
          child: const Text("abrir"),
        ),
      ),
    ));
    await t.tap(find.text("abrir"));
    await t.pumpAndSettle();
    await t.tap(find.text(boton));
    await t.pumpAndSettle();
    return res;
  }

  testWidgets('cancelar devuelve false', (t) async {
    expect(await abrir(t, "Cancel"), isFalse);
  });

  testWidgets('borrar devuelve true', (t) async {
    expect(await abrir(t, "Delete"), isTrue);
  });
}
