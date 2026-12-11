import 'package:stickers/src/telemetry/telemetry.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_editor/image_editor.dart';
import 'package:path_provider/path_provider.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:whatsapp_stickers_plus/exceptions.dart';

bool isValidURL(String input) {
  final url = Uri.tryParse(input);
  if (url == null) return false;
  if (url.scheme != "http" && url.scheme != "https") return false;
  if (url.host.isEmpty) return false;
  return url.isAbsolute;
}

String? titleValidator(String? value, BuildContext context) {
  if (value == null || value.isEmpty) {
    return AppLocalizations.of(context)!.pleaseEnterTitle;
  }
  return null;
}

String? authorValidator(String? value, BuildContext context) {
  if (value == null || value.isEmpty) {
    return AppLocalizations.of(context)!.pleaseEnterAuthor;
  }
  return null;
}

Future<void> sendToWhatsappWithErrorHandling(StickerPack pack, BuildContext context) async {
  try {
    await pack.sendToWhatsapp();
  } on WhatsappStickersAlreadyAddedException catch (_) {
  } on WhatsappStickersCancelledException catch (_) {
    // El usuario canceló en WhatsApp: no es un error.
  } on WhatsappStickersException catch (e, st) {
    Telemetry.error('WhatsApp', e.cause ?? 'WhatsApp rechazó el pack', e, st);
    showDialog(
      context: navigatorKey.currentContext!,
      builder: (_) => ErrorDialog(
        title: AppLocalizations.of(context)!.couldnTAddStickerPack,
        message: e.cause ?? e.runtimeType.toString(),
        details: st.toString(),
      ),
    );
  } on PlatformException catch (e, st) {
    Telemetry.error('WhatsApp', e.message ?? e.code, e, st);
    if (e.message == "WhatsApp is not installed on target device!") {
      showDialog(
          context: navigatorKey.currentContext!,
          builder: (_) => ErrorDialog(
              title: AppLocalizations.of(context)!.couldnTAddStickerPack,
              message: AppLocalizations.of(context)!.whatsappNotInstalled));
    } else {
      showDialog(
          context: navigatorKey.currentContext!,
          builder: (_) => ErrorDialog(
                title: AppLocalizations.of(context)!.couldnTAddStickerPack,
                message: e.message ?? "",
                details: 'PlatformException(${e.code}, ${e.message}, ${e.details})\n${e.stacktrace ?? ''}\n$st',
              ));
    }
  } on Exception catch (e, st) {
    Telemetry.error('WhatsApp', 'No se pudo añadir el pack', e, st);
    showDialog(
        context: navigatorKey.currentContext!,
        builder: (_) => ErrorDialog(
            title: AppLocalizations.of(context)!.couldnTAddStickerPack, message: e.toString(), details: st.toString()));
  }
}

int colCount(double width) {
  if (width < 500) {
    return 3;
  } else if (width < 800) {
    return 6;
  } else {
    return 9;
  }
}

