import 'package:stickers/src/telemetry/telemetry.dart';
import 'dart:io';

import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/mejoras/ejecutor_unico.dart';

final EjecutorUnico _ejecutorExportar = EjecutorUnico();

/// Borra las carpetas `pack_*` y los `.zip` de exportaciones anteriores, salvo [conservarZip].
Future<void> limpiarExportaciones(Directory exportDir, {File? conservarZip}) async {
  if (!await exportDir.exists()) return;
  await for (final e in exportDir.list(followLinks: false)) {
    final nombre = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
    final esCarpeta = e is Directory && nombre.startsWith("pack_");
    final esZip = e is File && nombre.toLowerCase().endsWith(".zip");
    if (!esCarpeta && !esZip) continue;
    if (conservarZip != null && e.path == conservarZip.path) continue;
    try {
      await e.delete(recursive: true);
    } catch (_) {}
  }
}

/// Exporta el pack ignorando llamadas simultáneas. Devuelve null si va bien o el mensaje de error.
Future<String?> exportarPackSeguro(StickerPack pack, {Future<void> Function(StickerPack)? exportador}) async {
  String? error;
  await _ejecutorExportar.ejecutar(() async {
    try {
      await (exportador ?? exportPack)(pack);
    } catch (e, st) {
      Telemetry.error('ExportPack', 'No se pudo exportar', e, st);
      error = e.toString();
    }
  });
  return error;
}
