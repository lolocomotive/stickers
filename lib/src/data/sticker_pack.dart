import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_editor/image_editor.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_previews.dart';
import 'package:stickers/src/data/storage.dart';
import 'package:stickers/src/globals.dart';
import 'package:whatsapp_stickers_plus/whatsapp_stickers.dart';

class StickerPack {
  String title;
  String author;
  String id;
  String imageDataVersion;
  bool animated;
  String? publisherWebsite;
  String? privacyPolicyWebsite;
  String? licenseAgreementWebsite;
  List<Sticker> stickers;

  /// Absolute path of the tray icon chosen by the user, if any.
  String? trayIcon;

  StickerPack(this.title, this.author, this.id, this.stickers, this.imageDataVersion, this.animated,
      {this.trayIcon, this.publisherWebsite, this.licenseAgreementWebsite, this.privacyPolicyWebsite});

  String get directory => "$packsDir/$id";

  /// The tray icon generated for WhatsApp, which requires a 96x96 PNG.
  String get whatsappTrayPath => "$directory/whatsapp_tray.png";

  /// Throws a [WhatsappStickersInvalidPackException] if WhatsApp wouldn't accept the pack.
  Future<void> sendToWhatsapp() async {
    await _createWhatsappTray();

    var stickerPack = WhatsappStickers(
      identifier: id,
      name: title,
      publisher: author,
      trayImageFileName: WhatsappStickerImage.fromFile(whatsappTrayPath),
      imageDataVersion: imageDataVersion,
      androidPlayStoreLink: playStoreUrl,
      publisherWebsite: publisherWebsite,
      privacyPolicyWebsite: privacyPolicyWebsite,
      licenseAgreementWebsite: licenseAgreementWebsite,
      animatedStickerPack: animated,
    );

    for (final sticker in stickers) {
      final sound = sticker.sound;
      stickerPack.addSticker(
        sticker.getWhatsappStickerImage(),
        sticker.emojis,
        sound: sound == null ? null : WhatsappStickerSound.fromFile(sound),
      );
    }

    debugPrint("Adding $title ($id)  v=$imageDataVersion to Whatsapp");
    await stickerPack.sendToWhatsApp();
  }

  /// Creates the file at [whatsappTrayPath]. It is missing if this fails, which
  /// is reported along with the other issues of the pack.
  Future<void> _createWhatsappTray() async {
    final output = File(whatsappTrayPath);
    if (await output.exists()) await output.delete();
    final source = trayIcon ?? stickers.firstOrNull?.source;
    if (source == null) return;

    ImageEditorOption scale = ImageEditorOption();
    scale.addOption(const ScaleOption(96, 96));
    scale.outputFormat = const OutputFormat.png();
    try {
      final data = await ImageEditor.editFileImage(file: File(source), imageEditorOption: scale);
      if (data != null) await output.writeAsBytes(data, flush: true);
    } catch (e) {
      debugPrint("Couldn't create the tray icon of $id: $e");
    }
  }

  /// Increments the version so WhatsApp picks up the changes, then saves the packs.
  Future<void> onEdit() {
    imageDataVersion = (int.parse(imageDataVersion) + 1).toString();
    return savePacks(packs);
  }

  /// Paths are stored relative to [packsDir].
  Map<String, Object?> toJson() {
    return {
      "id": id,
      "title": title,
      "author": author,
      "imageDataVersion": imageDataVersion,
      "animated": animated,
      "stickers": stickers.map((sticker) => sticker.toJson()).toList(),
      "trayIcon": trayIcon == null ? null : relativePath(trayIcon!, packsDir),
      "publisherWebsite": publisherWebsite,
      "privacyPolicyWebsite": privacyPolicyWebsite,
      "licenseAgreementWebsite": licenseAgreementWebsite,
    };
  }

  /// Resolves the stored paths against [root], [packsDir] by default.
  factory StickerPack.fromJson(Map<String, dynamic> json, {String? root}) {
    root ??= packsDir;
    final trayIcon = json["trayIcon"] as String?;
    return StickerPack(
      json["title"],
      json["author"],
      json["id"],
      (json["stickers"] as List).map((sticker) => Sticker.fromJson(sticker, root: root)).toList(),
      "${json["imageDataVersion"] ?? 1}",
      json["animated"] ?? false,
      trayIcon: trayIcon == null ? null : resolvePath(trayIcon, root),
      publisherWebsite: json["publisherWebsite"],
      privacyPolicyWebsite: json["privacyPolicyWebsite"],
      licenseAgreementWebsite: json["licenseAgreementWebsite"],
    );
  }

  /// Uses a copy of the sticker at [source] as tray icon, and saves the packs.
  Future<void> setTray(String source) async {
    await cleanUpFinished();
    await Directory(directory).create(recursive: true);
    final output = await File(source).copy("$directory/tray.${extensionOf(source)}");
    await FileImage(output).evict();
    await StickerPreviews.remove(output.path);
    await _replaceTray(output.path);
  }

  /// Saves the packs with [path] as tray icon, then deletes the previous one.
  Future<void> _replaceTray(String path) async {
    final previous = trayIcon;
    trayIcon = path;
    await onEdit();
    // Older versions used a sticker as tray icon, which must be kept.
    if (previous != null && previous != path && baseName(previous).startsWith("tray.")) {
      try {
        await File(previous).delete();
      } catch (_) {}
      await StickerPreviews.remove(previous);
    }
  }

  /// Makes [data], a WebP image, the tray icon and saves the packs.
  Future<void> setTrayData(Uint8List data) async {
    await cleanUpFinished();
    await Directory(directory).create(recursive: true);
    final output = File("$directory/tray.webp");
    await output.writeAsBytes(data, flush: true);
    await FileImage(output).evict();
    await StickerPreviews.remove(output.path);
    await _replaceTray(output.path);
  }
}
