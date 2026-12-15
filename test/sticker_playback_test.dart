import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/data/sticker_previews.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/sticker_pack_page.dart';
import 'package:stickers/src/widgets/sticker_pack_preview_card.dart';
import 'package:stickers/src/widgets/sticker_player.dart';
import 'package:stickers/src/widgets/sticker_thumbnail.dart';
import 'package:stickers/src/settings/settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load();
    final root = Directory.systemTemp.path.replaceAll("\\", "/");
    packsDir = "$root/packs";
    previewsDir = "$root/previews";
    AnimatedSticker.createPlayer = (_) => _FakePlayer();
    // No previews, so the stickers themselves are played.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('de.loicezt.stickers/methods'),
      (_) async => false,
    );
  });

  Widget app(Widget home) => MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  );

  _FakePlayer player(WidgetTester tester, int item) =>
      tester.state<AnimatedStickerState>(find.byKey(ValueKey(item), skipOffstage: false)).player as _FakePlayer;

  Widget list() => Scaffold(
    body: ListView.builder(
      itemExtent: 100,
      itemCount: 50,
      itemBuilder: (_, index) => AnimatedSticker(key: ValueKey(index), file: File("$packsDir/p/$index.webp")),
    ),
  );

  testWidgets("only stickers in view play", (tester) async {
    await tester.pumpWidget(app(list()));
    await tester.pumpAndSettle();
    // The test screen is 600 high, and the list also builds the items up to 250 below.
    expect(player(tester, 5).isPlaying, isTrue);
    expect(player(tester, 6).isPlaying, isFalse);

    await tester.drag(find.byType(ListView), const Offset(0, -250));
    await tester.pumpAndSettle();
    expect(player(tester, 6).isPlaying, isTrue);
    expect(player(tester, 0).isPlaying, isFalse);
  });

  testWidgets("stickers don't play if it's turned off in the settings", (tester) async {
    settings.animateStickers.value = false;
    await tester.pumpWidget(app(list()));
    await tester.pumpAndSettle();
    expect(player(tester, 0).isPlaying, isFalse);

    settings.animateStickers.value = true;
    await tester.pumpAndSettle();
    expect(player(tester, 0).isPlaying, isTrue);

    settings.animateStickers.value = false;
    await tester.pumpAndSettle();
    expect(player(tester, 0).isPlaying, isFalse);
  });

  testWidgets("previews are only shown if stickers play", (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('de.loicezt.stickers/methods'),
      (_) async => true,
    );
    final file = File("$packsDir/p/preview.webp");
    await StickerPreviews.create(file.path);
    final opened = <String>[];
    AnimatedSticker.createPlayer = (path) {
      opened.add(path);
      return _FakePlayer(opened);
    };
    settings.animateStickers.value = false;
    await tester.pumpWidget(app(AnimatedSticker(file: file)));
    await tester.pumpAndSettle();
    expect(opened, [file.path]);

    settings.animateStickers.value = true;
    await tester.pumpAndSettle();
    expect(opened.last, "$previewsDir/p/preview.webp");

    settings.animateStickers.value = false;
    await tester.pumpAndSettle();
    expect(opened.last, file.path);
  });

  testWidgets("stickers pause below a dialog, but not in it", (tester) async {
    await tester.pumpWidget(app(list()));
    await tester.pumpAndSettle();
    showDialog(
      context: tester.element(find.byType(ListView)),
      builder: (_) => Dialog(
        child: SizedBox(
          height: 10,
          child: AnimatedSticker(key: const ValueKey(100), file: File("$packsDir/p/100.webp")),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(player(tester, 0).isPlaying, isFalse);
    expect(player(tester, 100).isPlaying, isTrue);

    Navigator.of(tester.element(find.byType(Dialog))).pop();
    await tester.pumpAndSettle();
    expect(player(tester, 0).isPlaying, isTrue);
  });

  testWidgets("opening a pack builds its page once, and closing it updates the card", (tester) async {
    final pack = StickerPack(
      "Pack",
      "Author",
      "p",
      [
        for (var i = 0; i < 2; i++) Sticker("$packsDir/p/$i.webp", ["x"], null),
      ],
      "1",
      true,
    );
    packs = [pack];
    await tester.pumpWidget(app(Scaffold(body: StickerPackPreviewCard(pack, () {}))));
    await tester.tap(find.text("Pack"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final page = tester.widget(find.byType(StickerPackPage));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget(find.byType(StickerPackPage)), same(page));
    await tester.pumpAndSettle();

    pack.title = "Renamed";
    Navigator.of(tester.element(find.byType(StickerPackPage))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(StickerPackPage), findsNothing);
    expect(find.text("Renamed"), findsOneWidget);
  });
}

class _FakePlayer extends ChangeNotifier implements StickerPlayer {
  _FakePlayer([this.opened]);

  final List<String>? opened;

  @override
  bool isPlaying = false;

  @override
  void open(String path) => opened?.add(path);

  @override
  void paint(Canvas canvas, Size size) {}
}
