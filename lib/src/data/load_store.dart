import 'package:stickers/src/telemetry/telemetry.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_archive/flutter_archive.dart';
import 'package:image_editor/image_editor.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/src/constants.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/mejoras/exportar_pack_robusto.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';

void savePacks(List<StickerPack> packs) async {
  File output = File("$packsDir/packs.json");
  final contenido = jsonEncode(packs.map((pack) => pack.toJson()).toList());
  final prefs = await SharedPreferences.getInstance();
  if (MejorasFlags.isEnabled(prefs, MejorasFlags.packsAPruebaDeCortes)) {
    await escribirPacksSeguro(output, contenido);
    return;
  }
  output.writeAsString(contenido);
}

Future<void> _colaEscritura = Future.value();

/// Escribe en un temporal y lo renombra, conservando la copia anterior en `.bak`,
/// de modo que un cierre a mitad de escritura no deje `packs.json` a medias.
/// Las escrituras se encadenan para que no se pisen entre sí.
Future<void> escribirPacksSeguro(File destino, String contenido) {
  final tarea = _colaEscritura.then((_) async {
    final tmp = File("${destino.path}.tmp");
    await tmp.writeAsString(contenido, flush: true);
    if (await destino.exists()) {
      await destino.copy("${destino.path}.bak");
    }
    await tmp.rename(destino.path);
  });
  _colaEscritura = tarea.catchError((_) {});
  return tarea;
}

/// Lee la lista de packs; si `packs.json` está corrupto prueba con la copia `.bak`
/// y, si tampoco sirve, aparta el fichero como `.corrupt` y devuelve una lista vacía.
Future<List<StickerPack>> leerPacksSeguro(File input) async {
  List<StickerPack> parse(String s) =>
      (jsonDecode(s) as List).map((json) => StickerPack.fromJson(json)).toList();
  try {
    return parse(await input.readAsString());
  } catch (e, st) {
    Telemetry.error('Packs', 'packs.json ilegible', e, st);
  }
  final bak = File("${input.path}.bak");
  try {
    if (await bak.exists()) {
      final lista = parse(await bak.readAsString());
      await input.copy("${input.path}.corrupt");
      await bak.copy(input.path);
      return lista;
    }
  } catch (e, st) {
    Telemetry.error('Packs', 'packs.json.bak ilegible', e, st);
  }
  try {
    await input.rename("${input.path}.corrupt");
  } catch (_) {}
  return List.empty(growable: true);
}

/// Crea una copia independiente de [original] dentro de [baseDir] (con sus ficheros),
/// con título "<título> (copia)" y un id nuevo. No la añade a ninguna lista.
Future<StickerPack> duplicarPack(StickerPack original, String baseDir) async {
  var id = "pack_${DateTime.timestamp().millisecondsSinceEpoch}";
  while (await Directory("$baseDir/$id").exists()) {
    id = "${id}_";
  }
  final dir = Directory("$baseDir/$id");
  await dir.create(recursive: true);
  final stickers = <Sticker>[];
  for (var i = 0; i < original.stickers.length; i++) {
    final s = original.stickers[i];
    final dest = "${dir.path}/copy_$i.${s.source.split('.').last}";
    await File(s.source).copy(dest);
    stickers.add(Sticker(dest, List<String>.from(s.emojis)));
  }
  String? tray;
  if (original.trayIcon != null) {
    tray = "${dir.path}/copy_tray.${original.trayIcon!.split('.').last}";
    await File(original.trayIcon!).copy(tray);
  }
  return StickerPack(
    "${original.title} (copia)",
    original.author,
    id,
    stickers,
    "1",
    original.animated,
    trayIcon: tray,
    publisherWebsite: original.publisherWebsite,
    privacyPolicyWebsite: original.privacyPolicyWebsite,
    licenseAgreementWebsite: original.licenseAgreementWebsite,
  );
}

Future<void> exportPack(StickerPack pack) =>
    Telemetry.measure('export_pack', () => _exportPack(pack), {'stickers': pack.stickers.length});

Future<void> _exportPack(StickerPack pack) async {
  Stopwatch sw = Stopwatch()..start();
  Directory exportDir = Directory(exportCacheDir);
  Directory packDir = Directory("${exportDir.path}/pack_${DateTime.timestamp().millisecondsSinceEpoch}/");
  await packDir.create(recursive: true);
  File jsonFile = File("${packDir.path}/pack.json");
  Map<String, dynamic> exportData = pack.toJson();
  //TODO Don't hardcode extensions
  for (var i = 0; i < pack.stickers.length; i++) {
    await File(pack.stickers[i].source).copy("${packDir.path}$i.webp");
    exportData["stickers"][i]["source"] = "$i.webp";
  }
  if (pack.trayIcon != null) {
    await File(pack.trayIcon!).copy("${packDir.path}tray.png");
    exportData["trayIcon"] = "tray.png";
  }
  debugPrint("Copy t=${sw.elapsedMilliseconds}ms");
  await jsonFile.writeAsString(jsonEncode(exportData));
  debugPrint("Json written  t=${sw.elapsedMilliseconds}ms");

  File zipFile = File("${exportDir.path}/${pack.title.replaceAll(RegExp("[^ \\-_!&a-zA-Z0-9]"), "_")}.zip");
  await ZipFile.createFromDirectory(sourceDir: packDir, zipFile: zipFile);

  debugPrint("Exported to: ${zipFile.path} t=${sw.elapsedMilliseconds}ms");
  final prefs = await SharedPreferences.getInstance();
  if (MejorasFlags.isEnabled(prefs, MejorasFlags.exportarPackRobusto)) {
    try {
      await packDir.delete(recursive: true);
    } catch (_) {}
    await limpiarExportaciones(exportDir, conservarZip: zipFile);
  }
  SharePlus.instance.share(ShareParams(files: [XFile(zipFile.path)]));
}

Future<void> importPack(File f) => Telemetry.measure(
    'import_pack', () => _importPack(f), {'detail': f.path.split('.').last.toLowerCase()});

Future<void> _importPack(File f) async {
  //TODO show progress
  Stopwatch sw = Stopwatch()..start();
  Directory importDir = Directory(mediaCacheDir);
  Directory unzipDir = Directory("${importDir.path}pack_${DateTime.timestamp().millisecondsSinceEpoch}/");
  await unzipDir.create(recursive: true);
  await ZipFile.extractToDirectory(zipFile: f, destinationDir: unzipDir);
  debugPrint("Unzip t=${sw.elapsedMilliseconds}ms");

  List<StickerPack> packsToAdd = [];

  switch (f.path.split(".").last.toLowerCase()) {
    case "wastickers":
      final dirContents = unzipDir.listSync();
      final pack = StickerPack(
          (await File("${unzipDir.path}title.txt").readAsString()).replaceAll("\n", ""),
          (await File("${unzipDir.path}author.txt").readAsString()).replaceAll("\n", ""),
          "pack_${DateTime.timestamp().millisecondsSinceEpoch}",
          dirContents
              .map((entry) => entry.path)
              .where((path) => path.toLowerCase().endsWith(".webp"))
              .map((path) => Sticker(path, ["❤"]))
              .toList(),
          "1000",
          false, // It's not possible to directly export animated packs from that app.
          trayIcon: dirContents.where((entry) => entry.path.toLowerCase().endsWith(".png")).firstOrNull?.path);
      packsToAdd.add(pack);
      break;
    case "stickify":
      final dirs = unzipDir.listSync().whereType<Directory>();
      for (final dir in dirs) {
        final json = jsonDecode(File("${dir.path}/contents.json").readAsStringSync());
        for (final packJson in json["sticker_packs"]) {
          final pack = StickerPack(
            packJson["name"],
            packJson["publisher"],
            packJson["identifier"],
            (packJson["stickers"] as List)
                .map((sticker) => Sticker(
                      "${dir.path}/${sticker["image_file"]}",
                      (sticker["emojis"] as List).isEmpty ? ["❤"] : sticker["emojis"],
                    ))
                .toList(),
            packJson["image_data_version"],
            packJson["animated_sticker_pack"],
            publisherWebsite: packJson["publisher_website"],
            licenseAgreementWebsite: packJson["license_agreement_website"],
            privacyPolicyWebsite: packJson["privacy_policy_website"],
          );
          packsToAdd.add(pack);
        }
      }
      break;
    default:
      //TODO support stickify's backup file format
      File jsonFile = File("${unzipDir.path}pack.json");
      final pack = StickerPack.fromJson(jsonDecode(await jsonFile.readAsString()));
      for (var sticker in pack.stickers) {
        sticker.source = unzipDir.path + sticker.source;
      }
      if (pack.trayIcon != null) {
        pack.trayIcon = unzipDir.path + pack.trayIcon!;
      }
      packsToAdd.add(pack);
  }
  debugPrint("Parse t=${sw.elapsedMilliseconds}ms");

  for (final pack in packsToAdd) {
    while (packs.where((p) => p.id == pack.id).isNotEmpty) {
      pack.id = "${pack.id}_";
    }
    await Directory("$packsDir/${pack.id}").create(recursive: true);

    for (var i = 0; i < pack.stickers.length; i++) {
      await File(pack.stickers[i].source).copy("$packsDir/${pack.id}/imported_$i.webp");
      pack.stickers[i].source = File("$packsDir/${pack.id}/imported_$i.webp").path;
    }
    if (pack.trayIcon != null) {
      await File("${pack.trayIcon}").copy("$packsDir/${pack.id}/imported_tray.webp");
      pack.trayIcon = File("$packsDir/${pack.id}/imported_tray.webp").path;
    }
    debugPrint("[${pack.id}] Copy t=${sw.elapsedMilliseconds}ms");
    packs.add(pack);
  }

  // Clean up - even if the same files are imported again, they are copied again so there's no point in caching them
  // There is no await here since we don't need to wait
  // until the deletion of the temporary folder is complete to move on
  unzipDir.delete(recursive: true);
  f.parent.delete(recursive: true);

  savePacks(packs);
}

Future<List<StickerPack>> getPacks() async {
  File input = File("$packsDir/packs.json");
  if (await input.exists()) {
    final prefs = await SharedPreferences.getInstance();
    if (MejorasFlags.isEnabled(prefs, MejorasFlags.packsAPruebaDeCortes)) {
      return leerPacksSeguro(input);
    }
    return (jsonDecode(await input.readAsString()) as List).map((json) => StickerPack.fromJson(json)).toList();
  }
  return List.empty(growable: true);
}

enum CropShape {
  rectangle,
  circle,
  roundedRect,
}

/// Applies a shape mask (circle, rounded rectangle) to the given image bytes.
Future<Uint8List> applyShapeMask(Uint8List imageBytes, CropShape shape, Size size) async {
  if (shape == CropShape.rectangle) return imageBytes;

  final codec = await ui.instantiateImageCodec(imageBytes);
  final frame = await codec.getNextFrame();
  final image = frame.image;

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, size.width, size.height));
  final rect = Rect.fromLTWH(0, 0, size.width, size.height);
  final clipPath = Path();

  if (shape == CropShape.circle) {
    clipPath.addOval(rect);
  } else if (shape == CropShape.roundedRect) {
    clipPath.addRRect(RRect.fromRectAndRadius(rect, Radius.circular(rect.shortestSide * 0.18)));
  }

  canvas.clipPath(clipPath);
  final paint = Paint()..isAntiAlias = true;
  canvas.drawImageRect(
    image,
    Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    rect,
    paint,
  );

  final picture = recorder.endRecording();
  final outputImage = await picture.toImage(size.width.toInt(), size.height.toInt());
  final byteData = await outputImage.toByteData(format: ui.ImageByteFormat.png);

  outputImage.dispose();
  image.dispose();
  codec.dispose();

  return byteData!.buffer.asUint8List();
}

Future<Uint8List> cropSticker(
        Rect cropRect, Uint8List rawImageData, StickerPack pack, int index, double rotation,
        {CropShape shape = CropShape.rectangle, OutputFormat formatoSalida = const OutputFormat.webp_lossy(50)}) =>
    Telemetry.measure(
        'crop_sticker',
        () => _cropSticker(cropRect, rawImageData, pack, index, rotation, shape: shape, formatoSalida: formatoSalida),
        {'detail': shape.name});

Future<Uint8List> _cropSticker(
    Rect cropRect, Uint8List rawImageData, StickerPack pack, int index, double rotation,
    {CropShape shape = CropShape.rectangle,
    OutputFormat formatoSalida = const OutputFormat.webp_lossy(50)}) async {
  // Apply crop then scale then put on 512x512 transparent image in center

  final crop = ImageEditorOption();
  Size oldSize = cropRect.size;
  crop.addOption(RotateOption(rotation.toInt()));
  crop.addOption(ClipOption.fromRect(cropRect));
  Size newSize;
  // Make the longest border exactly 512 pixels wide, preserving aspect ratio
  if (oldSize.height > oldSize.width) {
    newSize = Size(oldSize.width * 512 / oldSize.height, 512);
  } else {
    newSize = Size(512, oldSize.height * 512 / oldSize.width);
  }
  crop.addOption(
    ScaleOption(
      newSize.width.toInt(),
      newSize.height.toInt(),
    ),
  );
  crop.outputFormat = const OutputFormat.png(); // Ensure the format supports transparency
  Uint8List intermediate = (await ImageEditor.editImage(image: rawImageData, imageEditorOption: crop))!;

  // Apply shape mask if circular or rounded rectangle
  if (shape != CropShape.rectangle) {
    intermediate = await applyShapeMask(intermediate, shape, newSize);
  }

  final option = ImageMergeOption(
    canvasSize: const Size.square(512),
    format: formatoSalida,
  );

  option.addImage(
    MergeImageConfig(
      image: MemoryImageSource(intermediate),
      position: ImagePosition(
        Offset((512 - newSize.width) / 2, (512 - newSize.height) / 2),
        newSize,
      ),
    ),
  );
  return (await ImageMerger.mergeToMemory(option: option))!;
}

/// Adds a sticker to a sticker pack
/// Copies the file to the required place
///
/// If [index] is 30 it changes the tray icon.
void addToPack(StickerPack pack, int index, Uint8List data) {
  Directory("$packsDir/${pack.id}").createSync(recursive: true);
  File output;
  if (index == 30) {
    output = File("$packsDir/${pack.id}/tray_${DateTime.now().millisecondsSinceEpoch}.webp");
    output.writeAsBytesSync(data);
    pack.trayIcon = output.path;
  } else {
    output = File("$packsDir/${pack.id}/sticker_${index}_${DateTime.now().millisecondsSinceEpoch}.webp");
    output.writeAsBytesSync(data);
    pack.stickers.add(Sticker(output.path, ["❤"]));
  }
  pack.onEdit();
  savePacks(packs);
  Telemetry.event(index == 30 ? 'tray_icon_set' : 'sticker_added', {'animated': pack.animated, 'bytes': data.length});
  // Clear media cache after importing a sticker
  print("Clearing media cache");
  Directory(mediaCacheDir).list().listen((entry) => entry.delete());
}

Future<File> saveTemp(Uint8List data, {String extension = "webp"}) async {
  File output = File("$mediaCacheDir/${DateTime.now().millisecondsSinceEpoch}.tmp.$extension");
  await output.writeAsBytes(data);
  return output;
}
