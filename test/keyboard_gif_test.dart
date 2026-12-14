import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/dialogs/keyboard_gif_sheet.dart';
import 'package:stickers/src/globals.dart';

void main() {
  testWidgets("saves the GIF inserted by the keyboard", (tester) async {
    final dir = Directory.systemTemp.createTempSync("keyboard_gif_test");
    addTearDown(() => dir.deleteSync(recursive: true));
    tempDir = dir.path;
    String? path;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => path = await pickKeyboardGif(context),
            child: const Text("Pick"),
          ),
        ),
      ),
    );
    await tester.tap(find.text("Pick"));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), "text");
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, isEmpty);

    final bytes = Uint8List.fromList([71, 73, 70]);
    final content = KeyboardInsertedContent(mimeType: "image/gif", uri: "content://gif", data: bytes);
    await tester.runAsync(() async {
      tester.widget<TextField>(find.byType(TextField)).contentInsertionConfiguration!.onContentInserted(content);
      await Future.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(File(path!).readAsBytesSync(), bytes);
  });
}
