import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/widgets/emoji_field.dart';

void main() {
  testWidgets("accepts up to 3 emojis and nothing else", (tester) async {
    final controller = TextEditingController(text: "❤");
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: EmojiField(controller: controller)),
      ),
    );
    Future<String> enter(String text) async {
      await tester.enterText(find.byType(TextField), text);
      return controller.text;
    }

    expect(await enter("a❤ 1"), "❤");
    expect(await enter("❤😀👍🏽"), "❤😀👍🏽");
    expect(await enter("❤😀👍🏽👨‍👩‍👧"), "😀👍🏽👨‍👩‍👧");
    expect(await enter(""), "");
  });
}
