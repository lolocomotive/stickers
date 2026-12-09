import 'package:shared_preferences/shared_preferences.dart';

/// Una mejora experimental que el usuario puede activar desde la app.
class Mejora {
  const Mejora(this.clave, this.titulo, this.descripcion);

  final String clave;
  final String titulo;
  final String descripcion;
}

/// Registro de mejoras experimentales y su estado (apagadas por defecto).
///
/// Se guardan en las SharedPreferences con el prefijo [prefijo].
class MejorasFlags {
  MejorasFlags._();

  static const prefijo = "mejoras_flags.";

  static const tituloPorDefectoPersistente = "titulo_por_defecto_persistente";

  static const miniaturasResilientes = "miniaturas_resilientes";

  static const etiquetasStickersAccesibles = "etiquetas_stickers_accesibles";

  static const resumenStickersEnPacks = "resumen_stickers_en_packs";

  static const confirmarBorradoSticker = "confirmar_borrado_sticker";

  static const versionPackPersistente = "version_pack_persistente";

  static const packsAPruebaDeCortes = "packs_a_prueba_de_cortes";

  static const duplicarPackFlag = "duplicar_pack";

  static const reordenarStickers = "reordenar_stickers";

  static const stickerComoIcono = "sticker_como_icono";

  static const compartirSticker = "compartir_sticker";

  static const deshacerBorradoPack = "deshacer_borrado_pack";

  static const copiarStickerAPack = "copiar_sticker_a_pack";

  static const avisoModoRapidoPackIncompleto = "aviso_modo_rapido_pack_incompleto";

  static const validarWebpSinTransparencia = "validar_webp_sin_transparencia";

  static const recorteSinPerdidas = "recorte_sin_perdidas";

  static const recorteConProgreso = "recorte_con_progreso";

  static const anadirVariosStickers = "anadir_varios_stickers";

  static const exportarPackRobusto = "exportar_pack_robusto";

  static const mejoras = <Mejora>[
    Mejora(
      tituloPorDefectoPersistente,
      "Recordar el título por defecto",
      "El título por defecto del modo rápido se conserva al reiniciar la app.",
    ),
    Mejora(
      miniaturasResilientes,
      "Miniaturas resilientes",
      "Si falta el archivo de un sticker, la cuadrícula del pack muestra un icono en lugar de un error.",
    ),
    Mejora(
      etiquetasStickersAccesibles,
      "Stickers accesibles con TalkBack",
      "Los stickers y el botón de añadir del pack se anuncian con su posición y su función.",
    ),
    Mejora(
      resumenStickersEnPacks,
      "Resumen de stickers en la lista de packs",
      "Cada pack muestra cuántos stickers tiene y cuántos faltan para poder añadirlo a WhatsApp.",
    ),
    Mejora(
      confirmarBorradoSticker,
      "Confirmar antes de borrar un sticker",
      "Pide confirmación al borrar un sticker para no perderlo por un toque accidental.",
    ),
    Mejora(
      versionPackPersistente,
      "Actualizar el pack en WhatsApp tras editarlo",
      "La versión del pack se guarda al editarlo, para que WhatsApp reciba los cambios aunque cierres la app.",
    ),
    Mejora(
      packsAPruebaDeCortes,
      "Proteger tus packs ante cierres inesperados",
      "Guarda la lista de packs de forma segura y, si el archivo se corrompe, recupera la copia anterior en lugar de perderlos.",
    ),
    Mejora(
      duplicarPackFlag,
      "Duplicar un pack",
      "Añade un botón en cada pack para crear una copia y probar cambios sin tocar el original.",
    ),
    Mejora(
      reordenarStickers,
      "Reordenar los stickers de un pack",
      "Al editar un sticker aparecen flechas para moverlo antes o después dentro del pack.",
    ),
    Mejora(
      stickerComoIcono,
      "Usar un sticker como icono del pack",
      "Al editar un sticker aparece un botón para elegirlo como icono del pack en WhatsApp.",
    ),
    Mejora(
      compartirSticker,
      "Compartir un sticker suelto",
      "Al editar un sticker aparece un botón para enviarlo a otra app sin exportar todo el pack.",
    ),
    Mejora(
      deshacerBorradoPack,
      "Deshacer el borrado de un pack",
      "Al borrar un pack aparece un aviso con «Deshacer» durante unos segundos antes de eliminar sus archivos.",
    ),
    Mejora(
      copiarStickerAPack,
      "Copiar un sticker a otro pack",
      "Al editar un sticker aparece un botón para copiarlo a otro pack del mismo tipo que tenga hueco.",
    ),
    Mejora(
      avisoModoRapidoPackIncompleto,
      "Aviso claro en el modo rápido",
      "Mientras el pack tenga menos de 3 stickers, el modo rápido muestra cuántos faltan en lugar de un error de WhatsApp.",
    ),
    Mejora(
      validarWebpSinTransparencia,
      "Aceptar stickers sin transparencia",
      "Los stickers de 512×512 sin partes transparentes ya no se rechazan al añadir el pack a WhatsApp.",
    ),
    Mejora(
      recorteSinPerdidas,
      "Recorte sin pérdida de calidad",
      "El recorte ya no comprime el sticker antes de editarlo: se conserva la nitidez y la calidad elegida en Ajustes se nota.",
    ),
    Mejora(
      recorteConProgreso,
      "Progreso al recortar",
      "El botón Hecho del recorte muestra que está trabajando, ignora los toques repetidos y avisa si el recorte falla.",
    ),
    Mejora(
      anadirVariosStickers,
      "Añadir varios stickers de una vez",
      "El botón + del pack permite elegir varias imágenes de la galería y las recorta una tras otra.",
    ),
    Mejora(
      exportarPackRobusto,
      "Exportar el pack con aviso de error",
      "Exportar avisa si falla, ignora los toques repetidos y ya no acumula copias del pack en el caché.",
    ),
  ];

  static bool isEnabled(SharedPreferences prefs, String clave) => prefs.getBool("$prefijo$clave") ?? false;

  static Future<void> setEnabled(SharedPreferences prefs, String clave, bool valor) async {
    await prefs.setBool("$prefijo$clave", valor);
  }
}
