import 'dart:io';

import 'package:flutter/material.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';

/// Packs a los que se puede copiar un sticker de [origen]: otros, del mismo tipo y con hueco.
List<StickerPack> packsDestinoParaCopia(List<StickerPack> todos, StickerPack origen) => todos
    .where((p) => !identical(p, origen) && p.id != origen.id && p.animated == origen.animated && p.stickers.length < 30)
    .toList();

int _contador = 0;

/// Copia el fichero de [sticker] al directorio de [destino] y lo añade al pack.
/// Devuelve null si el fichero no existe o el destino está lleno. No guarda la lista de packs.
Future<Sticker?> copiarStickerAPack(Sticker sticker, StickerPack destino, String baseDir) async {
  if (destino.stickers.length >= 30) return null;
  final origen = File(sticker.source);
  if (!await origen.exists()) return null;
  final dir = Directory("$baseDir/${destino.id}");
  await dir.create(recursive: true);
  final ext = sticker.source.split('.').last;
  final ruta = "${dir.path}/copy_${DateTime.now().microsecondsSinceEpoch}_${_contador++}.$ext";
  await origen.copy(ruta);
  final nuevo = Sticker(ruta, List<String>.from(sticker.emojis));
  destino.stickers.add(nuevo);
  return nuevo;
}

/// Diálogo para elegir el pack de destino; devuelve el pack elegido.
class DialogoCopiarStickerAPack extends StatelessWidget {
  const DialogoCopiarStickerAPack(this.destinos, {super.key});

  final List<StickerPack> destinos;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text("Copiar a otro pack"),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final p in destinos)
              ListTile(
                title: Text(p.title),
                subtitle: Text("${p.author} · ${p.stickers.length} de 30 stickers"),
                onTap: () => Navigator.of(context).pop(p),
              ),
          ],
        ),
      ),
    );
  }
}
