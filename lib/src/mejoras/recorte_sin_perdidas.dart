import 'package:image_editor/image_editor.dart';

/// Formato de la imagen intermedia del recorte: PNG si el flag está activo
/// (evita comprimir con pérdida dos veces), WebP con pérdida (calidad 50) si no.
OutputFormat formatoIntermedioRecorte(bool sinPerdidas) =>
    sinPerdidas ? const OutputFormat.png() : const OutputFormat.webp_lossy(50);

String extensionIntermedioRecorte(bool sinPerdidas) => sinPerdidas ? "png" : "webp";
