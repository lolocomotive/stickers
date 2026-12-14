import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:share_handler/share_handler.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/data/storage.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/crop_page.dart';
import 'package:stickers/src/pages/edit_page.dart';
import 'package:stickers/src/pages/fonts_manager_page.dart';
import 'package:stickers/src/pages/select_pack_page.dart';
import 'package:stickers/src/pages/sticker_pack_page.dart';
import 'package:stickers/src/pages/sticker_packs_page.dart';
import 'package:stickers/src/pages/video_crop_page.dart';
import 'package:stickers/src/util.dart';

import 'settings/settings_page.dart';

/// The Widget that configures your application.
class StickersApp extends StatefulWidget {
  const StickersApp({super.key, this.lightDynamic, this.darkDynamic});

  /// The system's dynamic color schemes, if the platform provides them.
  final ColorScheme? lightDynamic;
  final ColorScheme? darkDynamic;

  @override
  State<StickersApp> createState() => StickersAppState();
}

class StickersAppState extends State<StickersApp> {
  @override
  void initState() {
    super.initState();
    initPlatformState();
  }

  SharedMedia? media;

  // Platform messages are asynchronous, so we initialize in an async method.
  Future<void> initPlatformState() async {
    final handler = ShareHandlerPlatform.instance;
    media = await handler.getInitialSharedMedia();
    if (media != null) {
      debugPrint("Initial Media received");
      await _processMedia(media!);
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
    // Rebuild the MaterialApp whenever the theme or language changes.
    return ListenableBuilder(
      listenable: Listenable.merge([settings.themeMode, settings.locale, settings.accentColor]),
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
            Locale('pt', ''),
          ],
          locale: Locale(settings.locale.value),

          // Use AppLocalizations to configure the correct application title
          // depending on the user's locale.
          //
          // The appTitle is defined in .arb files found in the localization
          // directory.
          onGenerateTitle: (BuildContext context) => AppLocalizations.of(context)!.appTitle,

          // Define a light and dark color theme. Then, read the user's
          // preferred ThemeMode (light, dark, or system default) from the
          // settings to display the correct theme.
          theme: _theme(Brightness.light, widget.lightDynamic),
          darkTheme: _theme(Brightness.dark, widget.darkDynamic),
          themeMode: settings.themeMode.value,
          navigatorKey: navigatorKey,

          // Define a function to handle named routes in order to support
          // Flutter web url navigation and deep linking.
          onGenerateRoute: (RouteSettings routeSettings) {
            return MaterialPageRoute<void>(
              settings: routeSettings,
              builder: (BuildContext context) {
                if (media != null) {
                  final page = SelectPackPage(media!);
                  media = null;
                  return page;
                }
                switch (routeSettings.name) {
                  case FontsManagerPage.routeName:
                    return FontsManagerPage();
                  case SettingsPage.routeName:
                    return const SettingsPage();
                  case VideoCropPage.routeName:
                    final args = routeSettings.arguments as EditArguments;
                    return VideoCropPage(
                      pack: args.pack,
                      index: args.index,
                      imagePath: args.mediaPath!,
                      returnResult: args.returnResult,
                    );
                  case CropPage.routeName:
                    final args = routeSettings.arguments as EditArguments;
                    return CropPage(
                      pack: args.pack,
                      index: args.index,
                      imagePath: args.mediaPath!,
                      returnCrop: args.returnResult,
                    );
                  case EditPage.routeName:
                    final args = routeSettings.arguments as EditArguments;
                    return EditPage(
                      args.pack,
                      args.index,
                      args.type,
                      editorData: args.editorData,
                      mediaPath: args.mediaPath,
                      returnResult: args.returnResult,
                      sound: args.sound,
                    );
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

  /// Builds the theme from the user's accent color, falling back to the
  /// system's dynamic colors, then to Flutter's default colors.
  ThemeData _theme(Brightness brightness, ColorScheme? dynamicScheme) {
    final accent = settings.accentColor.value;
    return ThemeData(
      brightness: brightness,
      colorScheme: accent == null ? dynamicScheme : ColorScheme.fromSeed(seedColor: accent, brightness: brightness),
      // ignore: deprecated_member_use
      sliderTheme: const SliderThemeData(year2023: false),
    );
  }

  Future<void> _processMedia(SharedMedia media) async {
    if (media.attachments == null || media.attachments!.isEmpty) return;

    final packAttachments = media.attachments!.where((a) {
      if (a == null) return false;
      final p = a.path.toLowerCase();
      return p.endsWith(".stickify") || p.endsWith(".zip") || p.endsWith(".wastickers");
    }).toList();

    if (packAttachments.isNotEmpty) {
      for (final attachment in packAttachments) {
        try {
          await importPack(File(attachment!.path));
          if (mounted) setState(() {});
          homeState?.update();
        } on Exception catch (e, st) {
          debugPrint(e.toString());
          debugPrintStack(stackTrace: st);
          if (mounted) {
            showDialog(
                context: navigatorKey.currentState!.context,
                builder: (context) => ErrorDialog(
                      message: AppLocalizations.of(context)!.checkIfFileValid,
                      title: AppLocalizations.of(context)!.importError,
                    ));
          }
        } finally {
          await deleteTemporaryFile(attachment!.path);
        }
      }
      return;
    }

    if (media.attachments!.first!.type != SharedAttachmentType.image) {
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
    if (settings.quickMode.value) {
      _quickAdd(media, settings.defaultTitle.value, settings.defaultAuthor.value);
      this.media = null;
    }
  }

  Future<void> _quickAdd(SharedMedia media, String defaultTitle, String defaultAuthor) async {
    final path = media.attachments!.first!.path;
    final rawImageData = await File(path).readAsBytes();
    await deleteTemporaryFile(path);
    final pack = packs.firstWhere((pack) => pack.stickers.length < 30 && !pack.animated, orElse: () {
      final pack = StickerPack(
        defaultTitle,
        defaultAuthor,
        uid(),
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
    await addToPack(pack, cropped);

    navigatorKey.currentState!.pushNamed("/pack", arguments: pack).then((value) {
      if (homeState != null) {
        homeState!.update();
      }
    });
    if (!mounted) return;
    await sendToWhatsapp(pack);
  }
}
