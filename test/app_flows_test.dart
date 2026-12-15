import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_handler/share_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/data/sticker_previews.dart';
import 'package:stickers/src/dialogs/progress_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/crop_page.dart';
import 'package:stickers/src/pages/select_pack_page.dart';
import 'package:stickers/src/settings/settings.dart';
import 'package:stickers/src/settings/settings_page.dart';
import 'package:stickers/src/sound/sticker_playback.dart';
import 'package:stickers/src/widgets/sound_panel.dart';
import 'package:stickers/src/widgets/sound_trimmer.dart';
import 'package:stickers/src/widgets/video_trim_bar.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const methods = MethodChannel('de.loicezt.stickers/methods');
  const sound = MethodChannel('de.loicezt.stickers/sound');

  late Directory root;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load();
    root = Directory.systemTemp.createTempSync("app_flows_test").absolute;
    final path = root.path.replaceAll("\\", "/");
    packsDir = "$path/packs";
    cacheDir = "$path/cache";
    previewsDir = "$cacheDir/previews";
    mediaCacheDir = "$cacheDir/media";
    tempDir = "$path/temp";
    for (final dir in [packsDir, previewsDir, mediaCacheDir, tempDir]) {
      Directory(dir).createSync(recursive: true);
    }
    messenger.setMockMethodCallHandler(methods, null);
  });

  tearDown(() => root.deleteSync(recursive: true));

  Widget app(Widget home, {Locale? locale, RouteFactory? onGenerateRoute}) => MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: locale,
    onGenerateRoute: onGenerateRoute,
    home: home,
  );

  File touch(String path) => File(path)..createSync(recursive: true);

  group("previews", () {
    /// Creates previews like the native side, once [gate] completes.
    void mockPreviews({Future<void>? gate, List<String>? created}) {
      messenger.setMockMethodCallHandler(methods, (call) async {
        if (call.method != "createPreview") return null;
        final args = call.arguments as Map;
        if (!File(args["source"]).existsSync()) return false;
        created?.add(args["source"]);
        await gate;
        touch(args["target"]);
        return true;
      });
    }

    StickerPack pack(String id, int count) => StickerPack(id, "a", id, [
      for (var i = 0; i < count; i++) Sticker(touch("$packsDir/$id/$i.webp").path, ["x"], null),
    ], "1", true);

    test("are deleted with their sticker", () async {
      mockPreviews();
      final p = pack("sticker", 2);
      packs = [p];
      for (final sticker in p.stickers) {
        expect(await StickerPreviews.create(sticker.source), isNotNull);
      }
      await deleteStickerFiles(p.stickers[0]);
      expect(File("$previewsDir/sticker/0.webp").existsSync(), isFalse);
      expect(File("$previewsDir/sticker/1.webp").existsSync(), isTrue);
    });

    test("are deleted with their pack, also those still being created", () async {
      mockPreviews();
      final p = pack("deleted", 2);
      final other = pack("other", 1);
      packs = [p, other];
      await StickerPreviews.create(p.stickers[0].source);
      await StickerPreviews.create(other.stickers[0].source);

      final gate = Completer<void>();
      mockPreviews(gate: gate.future);
      final pending = StickerPreviews.create(p.stickers[1].source);
      await pumpEventQueue();
      await deletePack(p);
      expect(Directory("$previewsDir/deleted").existsSync(), isFalse);

      gate.complete();
      expect(await pending, isNull);
      expect(StickerPreviews.of(p.stickers[1].source), isNull);
      expect(File("$previewsDir/deleted/1.webp").existsSync(), isFalse);
      expect(File("$previewsDir/other/0.webp").existsSync(), isTrue);
    });

    test("are not created while animated stickers are turned off", () async {
      final gate = Completer<void>();
      final created = <String>[];
      mockPreviews(gate: gate.future, created: created);
      final p = pack("off", 3);
      packs = [p];
      StickerPreviews.createAll(packs);
      await pumpEventQueue();
      expect(created, hasLength(1));

      // The one being created is finished, but not the others.
      settings.animateStickers.value = false;
      gate.complete();
      await Future.delayed(const Duration(milliseconds: 50));
      StickerPreviews.createAll(packs);
      StickerPreviews.create(p.stickers[2].source).ignore();
      await Future.delayed(const Duration(milliseconds: 50));
      expect(created, hasLength(1));
    });
  });

  group("progress dialog", () {
    Future<NavigatorState> navigator(WidgetTester tester) async {
      await tester.pumpWidget(app(const Scaffold()));
      return tester.state<NavigatorState>(find.byType(Navigator));
    }

    testWidgets("isn't shown for fast tasks", (tester) async {
      final task = Completer<int>();
      final result = runWithProgress(await navigator(tester), title: "Working", task: (_) => task.future);
      await tester.pump(const Duration(milliseconds: 250));
      task.complete(1);
      expect(await result, 1);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text("Working"), findsNothing);
    });

    testWidgets("shows the progress of slow tasks, and closes when they fail", (tester) async {
      final task = Completer<int>();
      late void Function(double, [String?]) report;
      Object? error;
      runWithProgress(
        await navigator(tester),
        title: "Working",
        task: (onProgress) {
          report = onProgress;
          return task.future;
        },
      ).then<void>((_) {}, onError: (Object e) {
        error = e;
      });
      await tester.pump(const Duration(milliseconds: 310));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text("Working"), findsOneWidget);
      report(.5);
      report(double.nan);
      await tester.pump();
      expect(tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, .5);

      task.completeError("failed");
      await tester.pumpAndSettle();
      expect(error, "failed");
      expect(find.text("Working"), findsNothing);
    });
  });

  testWidgets("the dropdowns in the settings are aligned in all languages", (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 3000);
    addTearDown(tester.view.reset);
    for (final locale in AppLocalizations.supportedLocales) {
      for (final method in VideoInputMethod.values) {
        settings.videoInputMethod.value = method;
        await tester.pumpWidget(app(SettingsPage(key: UniqueKey()), locale: locale));
        await tester.pump();
        final tiles = find.byWidgetPredicate((w) => w is DropdownButton<int>);
        expect(tiles, findsNWidgets(6));
        final right = {for (var i = 0; i < 6; i++) tester.getTopRight(tiles.at(i)).dx};
        expect(right, hasLength(1), reason: "$locale $method");
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets("a shared video can only be added to animated packs", (tester) async {
    StickerPack pack(String title, bool animated) => StickerPack(title, "a", title, [], "1", animated);
    packs = [pack("Static", false), pack("Animated", true)];
    final opened = <RouteSettings>[];
    await tester.pumpWidget(
      app(
        SelectPackPage(
          SharedMedia(
            attachments: [SharedAttachment(path: "/shared/video.mp4", type: SharedAttachmentType.video)],
          ),
        ),
        onGenerateRoute: (route) {
          opened.add(route);
          return MaterialPageRoute(builder: (_) => const Scaffold());
        },
      ),
    );
    await tester.tapAt(tester.getCenter(find.text("Static")));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    await tester.tapAt(tester.getCenter(find.text("Animated")));
    await tester.pumpAndSettle();
    expect(opened.single.name, "/crop_video");
    expect((opened.single.arguments as EditArguments).pack.title, "Animated");
  });

  group("trimming a sound", () {
    final calls = <MethodCall>[];

    setUp(() {
      VideoPlayerPlatform.instance = _FakeVideoPlayer();
      calls.clear();
      messenger.setMockMethodCallHandler(sound, (call) async {
        calls.add(call);
        return switch (call.method) {
          "pickFile" => true,
          "duration" => 60 * 1000000,
          "encode" => "encoded.m4a",
          _ => null,
        };
      });
    });

    Future<(StickerPlayback, List<String?>, GlobalKey<SoundPanelState>)> open(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      addTearDown(tester.view.reset);
      final playback = StickerPlayback();
      addTearDown(playback.dispose);
      final sounds = <String?>[];
      final key = GlobalKey<SoundPanelState>();
      await tester.pumpWidget(
        app(
          Scaffold(
            body: ListenableBuilder(
              // Like the edit page.
              listenable: playback.isTrimming,
              builder: (_, _) => SoundPanel(
                key: key,
                playback: playback,
                sound: null,
                onChanged: (path) async => sounds.add(path),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.music_note));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(SoundTrimmer), findsOneWidget);
      expect(playback.isTrimming.value, isTrue);
      expect(tester.takeException(), isNull);
      return (playback, sounds, key);
    }

    testWidgets("happens next to the sticker, and creates the selected part", (tester) async {
      final (playback, sounds, _) = await open(tester);
      expect(playback.soundDuration, const Duration(seconds: 10));
      // Moves the selection, which is the first half of the bar.
      final bar = tester.getRect(find.byType(VideoTrimBar));
      await tester.dragFrom(Offset(bar.left + 60, bar.center.dy), const Offset(40, 0));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byIcon(Icons.check));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final encode = calls.singleWhere((call) => call.method == "encode").arguments as Map;
      expect(encode["startUs"], greaterThan(0));
      expect(encode["endUs"] - encode["startUs"], closeTo(10 * 1000000, 10));
      expect(sounds, ["encoded.m4a"]);
      expect(find.byType(SoundTrimmer), findsNothing);
    });

    testWidgets("can be cancelled, also by going back", (tester) async {
      final (playback, sounds, key) = await open(tester);
      expect(key.currentState!.cancel(), isTrue);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(SoundTrimmer), findsNothing);
      expect(playback.isTrimming.value, isFalse);
      expect(playback.hasSound, isFalse);
      expect(sounds, isEmpty);
      expect(key.currentState!.cancel(), isFalse);
    });
  });
}

/// Plays nothing, but answers like the real one.
class _FakeVideoPlayer extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async => 1;

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream.value(
    VideoEvent(eventType: VideoEventType.initialized, duration: const Duration(minutes: 1), size: Size.zero),
  );

  @override
  Future<void> dispose(int playerId) async {}

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> play(int playerId) async {}

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {}

  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
}
