import 'package:stickers/src/telemetry/telemetry.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:share_handler/share_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/src/mejoras/aviso_modo_rapido.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/telemetry/screen_tracker.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/media_kind.dart';
import 'package:stickers/src/pages/crop_page.dart';
import 'package:stickers/src/pages/edit_page.dart';
import 'package:stickers/src/mejoras/mejoras_page.dart';
import 'package:stickers/src/pages/fonts_manager_page.dart';
import 'package:stickers/src/pages/select_pack_page.dart';
import 'package:stickers/src/pages/sticker_pack_page.dart';
import 'package:stickers/src/pages/sticker_packs_page.dart';
import 'package:stickers/src/pages/video_crop_page.dart';
import 'package:stickers/src/twitter_media.dart';
import 'package:stickers/src/util.dart';

import 'settings/settings_controller.dart';
import 'settings/settings_page.dart';

/// The Widget that configures your application.
class StickersApp extends StatefulWidget {
  static StickersAppState? of(BuildContext context) => context.findAncestorStateOfType<StickersAppState>();

  const StickersApp({
    super.key,
    required this.settingsController,
  });

  final SettingsController settingsController;

  @override
  State<StickersApp> createState() => StickersAppState();
}

class StickersAppState extends State<StickersApp> {
  late Locale _locale;
  final _screens = ScreenTracker();

  @override
  void initState() {
    super.initState();
    _locale = Locale.fromSubtags(languageCode: widget.settingsController.locale);
    initPlatformState();
  }

  @override
  void dispose() {
    _screens.dispose();
    super.dispose();
  }

  void setLocale(Locale value) {
    setState(() {
      _locale = value;
    });
  }

  SharedMedia? media;
  TweetMedia? pending;

  // Platform messages are asynchronous, so we initialize in an async method.
  Future<void> initPlatformState() async {
    final handler = ShareHandlerPlatform.instance;
    media = await handler.getInitialSharedMedia();
    if (media != null) {
      debugPrint("Initial Media received");
      final received = media!;
      media = null;
      await _processMedia(received);
      setState(() {});
      homeState?.setState(() {});
    }
    handler.sharedMediaStream.listen((SharedMedia media) async {
      navigatorKey.currentState!.pushNamedAndRemoveUntil('/', (Route<dynamic> route) => false);
      if (!mounted) return;
      debugPrint("Media Stream received");
      await _processMedia(media);
      setState(() {});
      homeState?.setState(() {});
    });
    if (!mounted) return;

    setState(() {
      // _platformVersion = platformVersion;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Glue the SettingsController to the MaterialApp.
    //
    // The ListenableBuilder Widget listens to the SettingsController for changes.
    // Whenever the user updates their settings, the MaterialApp is rebuilt.
    return ListenableBuilder(
      listenable: widget.settingsController,
      builder: (BuildContext context, Widget? child) {
        return MaterialApp(
          // Providing a restorationScopeId allows the Navigator built by the
          // MaterialApp to restore the navigation stack when a user leaves and
          // returns to the app after it has been killed while running in the
          // background.
          restorationScopeId: 'app',

          // Provide the generated AppLocalizations to the MaterialApp. This
          // allows descendant Widgets to display the correct translations
          // depending on the user's locale.
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [
            Locale('en', ''), // English, no country code
            Locale('de', ''),
            Locale('fr', ''),
            Locale('ru', ''),
          ],
          locale: _locale,

          // Use AppLocalizations to configure the correct application title
          // depending on the user's locale.
          //
          // The appTitle is defined in .arb files found in the localization
          // directory.
          onGenerateTitle: (BuildContext context) => AppLocalizations.of(context)!.appTitle,

          // Define a light and dark color theme. Then, read the user's
          // preferred ThemeMode (light, dark, or system default) from the
          // SettingsController to display the correct theme.
          theme: ThemeData(),
          darkTheme: ThemeData.dark(),
          themeMode: widget.settingsController.themeMode,
          navigatorKey: navigatorKey,
          navigatorObservers: [_screens],

          // Define a function to handle named routes in order to support
          // Flutter web url navigation and deep linking.
          onGenerateRoute: (RouteSettings routeSettings) {
            return MaterialPageRoute<void>(
              settings: routeSettings,
              builder: (BuildContext context) {
                if (pending != null) {
                  final page = SelectPackPage(pending!.path, type: pending!.type);
                  pending = null;
                  return page;
                }
                if (media != null) {
                  final page = SelectPackPage(media!.attachments!.first!.path);
                  media = null;
                  return page;
                }
                switch (routeSettings.name) {
                  case FontsManagerPage.routeName:
                    return FontsManagerPage();
                  case MejorasPage.routeName:
                    return const MejorasPage();
                  case SettingsPage.routeName:
                    return SettingsPage(controller: widget.settingsController);
                  case VideoCropPage.routeName:
                    final args = routeSettings.arguments as EditArguments;
                    return VideoCropPage(
                      pack: args.pack,
                      index: args.index,
                      imagePath: args.mediaPath,
                    );
                  case CropPage.routeName:
                    final args = routeSettings.arguments as EditArguments;
                    return CropPage(
                      pack: args.pack,
                      index: args.index,
                      imagePath: args.mediaPath,
                    );
                  case EditPage.routeName:
                    final args = routeSettings.arguments as EditArguments;
                    return EditPage(args.pack, args.index, args.mediaPath, args.type, fitMode: args.fitMode);
                  case StickerPackPage.routeName:
                    return StickerPackPage(routeSettings.arguments as StickerPack, () {
                      setState(() {});
                    });
                  case StickerPacksPage.routeName:
                  default:
                    return const StickerPacksPage();
                }
              },
            );
          },
        );
      },
    );
  }

  Future<void> _processMedia(SharedMedia media) async {
    final tweetId = extractTweetId(media.content);
    if (tweetId != null && (media.attachments == null || media.attachments!.isEmpty)) {
      final ctx = navigatorKey.currentState?.context;
      if (ctx != null) {
        showDialog(
          context: ctx,
          barrierDismissible: false,
          builder: (_) => const Center(child: CircularProgressIndicator()),
        );
      }
      try {
        Telemetry.event('shared_media', {'detail': 'tweet'});
        final tweetMedia = await Telemetry.measure('tweet_download', () => downloadTweetMedia(tweetId));
        navigatorKey.currentState?.pop();
        pending = tweetMedia;
        // Rebuild the home route so it resolves to the pack selection page.
        navigatorKey.currentState?.pushNamedAndRemoveUntil('/', (route) => false);
      } on Exception catch (e, st) {
        Telemetry.error('Tweet', 'No se pudo descargar el tuit', e, st);
        navigatorKey.currentState?.pop();
        final errCtx = navigatorKey.currentState?.context;
        if (errCtx != null && errCtx.mounted) {
          showDialog(
            context: errCtx,
            builder: (context) => ErrorDialog(
              message: e.toString(),
              title: AppLocalizations.of(context)!.unrecognizedFormat,
            ),
          );
        }
      }
      return;
    }
    // Shares without any file (plain text, ...) have nothing for us.
    if (media.attachments == null || media.attachments!.isEmpty || media.attachments!.first == null) return;
    if (media.attachments!.first!.path.toLowerCase().endsWith(".stickify") ||
        media.attachments!.first!.path.toLowerCase().endsWith(".zip") ||
        media.attachments!.first!.path.toLowerCase().endsWith(".wastickers")) {
      try {
        await importPack(File(media.attachments!.first!.path));
        if (context.mounted) setState(() {});
      } on Exception catch (e, st) {
        Telemetry.error('ImportPack', 'No se pudo importar el pack compartido', e, st);
        if (mounted) {
          showDialog(
              context: navigatorKey.currentState!.context,
              builder: (context) => ErrorDialog(
                    message: AppLocalizations.of(context)!.checkIfFileValid,
                    title: AppLocalizations.of(context)!.importError,
                  ));
        }
      }
      return;
    }
    // Any image, GIF or video is welcome; the file content decides, not the MIME type the sender claimed.
    final kind = await detectMediaKind(media.attachments!.first!.path);
    Telemetry.event('shared_media', {'detail': kind.name});
    if (kind == MediaKind.unknown) {
      Telemetry.warn('SharedMedia', 'Formato no reconocido: .${media.attachments!.first!.path.split('.').last}');
      if (mounted) {
        showDialog(
            context: navigatorKey.currentState!.context,
            builder: (context) => ErrorDialog(
                  message: AppLocalizations.of(context)!.unrecognizedFormat,
                  title: AppLocalizations.of(context)!.unrecognizedFormat,
                ));
      }
      return;
    }
    this.media = media;
    // Quick mode only knows how to make static stickers; animated media goes through the pack selector.
    if (widget.settingsController.quickMode && kind == MediaKind.image) {
      Telemetry.measure('quick_add',
          () => _quickAdd(media, widget.settingsController.defaultTitle, widget.settingsController.defaultAuthor));
      this.media = null;
    }
  }

  Future<void> _quickAdd(SharedMedia media, String defaultTitle, String defaultAuthor) async {
    final rawImageData = File(media.attachments!.first!.path).readAsBytesSync();
    final pack = packs.firstWhere((pack) => pack.stickers.length < 30 && !pack.animated, orElse: () {
      final pack = StickerPack(
        defaultTitle,
        defaultAuthor,
        "pack_${DateTime.now().millisecondsSinceEpoch}",
        [],
        "0",
        false, // TODO add support for animated stickers in auto-generated
      );
      packs.add(pack);
      savePacks(packs);
      return pack;
    });
    final index = pack.stickers.length;
    final img = await decodeImageFromList(rawImageData);
    final cropRect = Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble());
    final cropped = await cropSticker(cropRect, rawImageData, pack, index, 0);
    addToPack(pack, index, cropped);

    navigatorKey.currentState!.pushNamed("/pack", arguments: pack).then((value) {
      if (homeState != null) {
        homeState!.update();
      }
    });
    if (!mounted) return;
    final prefs = await SharedPreferences.getInstance();
    final aviso = MejorasFlags.isEnabled(prefs, MejorasFlags.avisoModoRapidoPackIncompleto)
        ? avisoPackIncompleto(pack.stickers.length)
        : null;
    final ctx = navigatorKey.currentContext;
    if (aviso != null && ctx != null && ctx.mounted) {
      ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(aviso)));
      return;
    }
    if (!mounted) return;
    await sendToWhatsappWithErrorHandling(pack, context);
  }
}
