import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/dialogs/keyboard_gif_sheet.dart';

const _channel = MethodChannel("de.loicezt.stickers/keyboard_gif");

void main() {
  late Directory dir;
  late List<String> calls;
  String? path;

  Future<void> open(WidgetTester tester) async {
    dir = Directory.systemTemp.createTempSync("keyboard_gif_test");
    addTearDown(() => dir.deleteSync(recursive: true));
    calls = [];
    path = null;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null));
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
  }

  /// Like KeyboardGifInput.kt once it saved the GIF.
  Future<void> receive(WidgetTester tester, String? path) => tester.binding.defaultBinaryMessenger
      .handlePlatformMessage(_channel.name, _channel.codec.encodeMethodCall(MethodCall("received", path)), (_) {});

  File createGif() => File("${dir.path}/keyboard.gif")..writeAsBytesSync([71, 73, 70]);

  testWidgets("returns the GIF inserted by the keyboard", (tester) async {
    await open(tester);
    expect(calls, ["show"]);
    final gif = createGif();
    await receive(tester, gif.path);
    await tester.pumpAndSettle();
    expect(find.byType(KeyboardGifSheet), findsNothing);
    expect(calls, ["show", "hide"]);
    expect(path, gif.path);
    expect(gif.existsSync(), isTrue);
  });

  testWidgets("can be used again if a GIF couldn't be saved", (tester) async {
    await open(tester);
    await receive(tester, null);
    await tester.pumpAndSettle();
    expect(find.text("Couldn't load media"), findsOneWidget);
    await tester.tap(find.byType(InputDecorator));
    expect(calls, ["show", "show"]);
    final gif = createGif();
    await receive(tester, gif.path);
    await tester.pumpAndSettle();
    expect(path, gif.path);
  });

  testWidgets("deletes a GIF received while closing", (tester) async {
    await open(tester);
    final gif = createGif();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.runAsync(() async {
      await receive(tester, gif.path);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(path, isNull);
    expect(gif.existsSync(), isFalse);
  });
}
