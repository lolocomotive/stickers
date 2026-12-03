import 'dart:io';

import 'package:flutter/material.dart';
import 'package:stickers/src/data/sticker_pack.dart';

/// Quita [pack] de [lista] y devuelve la posición que ocupaba (-1 si no estaba).
int quitarPack(List<StickerPack> lista, StickerPack pack) {
  final i = lista.indexOf(pack);
  if (i >= 0) lista.removeAt(i);
  return i;
}

/// Devuelve [pack] a su posición original (o al final si la lista es ahora más corta).
void restaurarPack(List<StickerPack> lista, StickerPack pack, int indice) {
  if (lista.contains(pack)) return;
  lista.insert(indice < 0 || indice > lista.length ? lista.length : indice, pack);
}

/// Borra el pack de la lista y ofrece "Deshacer" durante unos segundos.
/// Los archivos solo se eliminan cuando el aviso se cierra sin deshacer.
void borrarPackConDeshacer({
  required ScaffoldMessengerState messenger,
  required List<StickerPack> lista,
  required StickerPack pack,
  required String directorio,
  required void Function() guardar,
  required void Function() refrescar,
}) {
  final indice = quitarPack(lista, pack);
  guardar();
  refrescar();
  messenger.hideCurrentSnackBar();
  messenger
      .showSnackBar(SnackBar(
        content: Text("Pack «${pack.title}» borrado"),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: "Deshacer",
          onPressed: () {
            restaurarPack(lista, pack, indice);
            guardar();
            refrescar();
          },
        ),
      ))
      .closed
      .then((motivo) {
    if (motivo == SnackBarClosedReason.action) return;
    if (lista.contains(pack)) return;
    final d = Directory(directorio);
    if (d.existsSync()) d.delete(recursive: true);
  });
}
