import 'package:stickers/src/telemetry/telemetry.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/checker_painter.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/constants.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/mejoras/copiar_sticker_a_pack.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';
import 'package:shared_preferences/shared_preferences.dart';

class EditStickerDialog extends StatefulWidget {
  final StickerPack pack;
  final int index;

  const EditStickerDialog(this.pack, this.index, {super.key});

  @override
  State<EditStickerDialog> createState() => _EditStickerDialogState();
}

class _EditStickerDialogState extends State<EditStickerDialog> {
  final formKey = GlobalKey<FormState>();
  final controller = TextEditingController();
  bool valid = true;
  bool _confirmarBorrado = false;
  bool _reordenar = false;
  bool _comoIcono = false;
  bool _compartir = false;
  bool _copiar = false;

  @override
  void initState() {
    super.initState();
    controller.text = widget.pack.stickers[widget.index].emojis.join();
    SharedPreferences.getInstance().then((prefs) {
      final activo = MejorasFlags.isEnabled(prefs, MejorasFlags.confirmarBorradoSticker);
      final reordenar = MejorasFlags.isEnabled(prefs, MejorasFlags.reordenarStickers);
      final icono = MejorasFlags.isEnabled(prefs, MejorasFlags.stickerComoIcono);
      final compartir = MejorasFlags.isEnabled(prefs, MejorasFlags.compartirSticker);
      final copiar = MejorasFlags.isEnabled(prefs, MejorasFlags.copiarStickerAPack);
      if (mounted && (activo || reordenar || icono || compartir || copiar)) {
        setState(() {
          _confirmarBorrado = activo;
          _reordenar = reordenar;
          _comoIcono = icono;
          _compartir = compartir;
          _copiar = copiar;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 4, 0, 8),
              child: Text(
                AppLocalizations.of(context)!.editSticker,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
            ),
            Container(
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(8)),
              clipBehavior: Clip.antiAlias,
              child: CustomPaint(
                painter: CheckerPainter(context),
                child: Image.file(File(widget.pack.stickers[widget.index].source)),
              ),
            ),
            if (_reordenar)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: "Mover antes",
                    onPressed: widget.index > 0 ? () => _mover(widget.index - 1) : null,
                    icon: const Icon(Icons.arrow_back),
                  ),
                  Text("${widget.index + 1} / ${widget.pack.stickers.length}"),
                  IconButton(
                    tooltip: "Mover después",
                    onPressed: widget.index < widget.pack.stickers.length - 1
                        ? () => _mover(widget.index + 1)
                        : null,
                    icon: const Icon(Icons.arrow_forward),
                  ),
                ],
              ),
            if (_comoIcono)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TextButton.icon(
                  onPressed: _usarComoIcono,
                  icon: const Icon(Icons.account_circle_outlined),
                  label: const Text("Usar como icono del pack"),
                ),
              ),
            if (_compartir)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TextButton.icon(
                  onPressed: _compartirSticker,
                  icon: const Icon(Icons.share),
                  label: const Text("Compartir sticker"),
                ),
              ),
            if (_copiar)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TextButton.icon(
                  onPressed: _copiarAOtroPack,
                  icon: const Icon(Icons.copy_all),
                  label: const Text("Copiar a otro pack"),
                ),
              ),
            Form(
              key: formKey,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    decoration: InputDecoration(
                        label: Text(AppLocalizations.of(context)!.associatedEmojis)),
                    textAlign: TextAlign.center,
                    validator: validator,
                    controller: controller,
                    onChanged: (value) {
                      setState(() {
                        valid = validator(value) == null;
                      });
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 24),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextButton(
                          onPressed: () async {
                            Telemetry.tap('sticker.delete');
                            if (_confirmarBorrado) {
                              final ok = await showDialog<bool>(
                                  context: context, builder: (_) => const ConfirmarBorradoStickerDialog());
                              if (ok != true || !context.mounted) return;
                            }
                            Navigator.of(context).pop();
                            File(widget.pack.stickers[widget.index].source).delete();
                            widget.pack.stickers.removeAt(widget.index);
                            widget.pack.onEdit();
                          },
                          child: Text(
                            AppLocalizations.of(context)!.deleteSticker,
                            style: TextStyle(color: Theme.of(context).colorScheme.error),
                          ),
                        ),
                        FilledButton(
                          onPressed: valid
                              ? () {
                                  if (formKey.currentState?.validate() == false) return;
                                  Telemetry.tap('sticker.save');
                                  widget.pack.stickers[widget.index].emojis =
                                      controller.value.text.characters.toList();
                                  widget.pack.onEdit();
                                  Navigator.of(context).pop();
                                }
                              : null,
                          child: Text(AppLocalizations.of(context)!.done),
                        ),
                      ],
                    ),
                  )
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _usarComoIcono() {
    Telemetry.tap('sticker.as_icon');
    final messenger = ScaffoldMessenger.of(context);
    final ok = usarStickerComoIcono(widget.pack, widget.index);
    if (ok) widget.pack.onEdit();
    Navigator.of(context).pop();
    messenger.showSnackBar(SnackBar(
        content: Text(ok ? "Icono del pack actualizado" : "No se pudo usar este sticker como icono")));
  }

  Future<void> _compartirSticker() async {
    Telemetry.tap('sticker.share');
    final messenger = ScaffoldMessenger.of(context);
    final origen = widget.pack.stickers[widget.index].source;
    if (!File(origen).existsSync()) {
      messenger.showSnackBar(const SnackBar(content: Text("No se encontró el archivo del sticker")));
      return;
    }
    try {
      await SharePlus.instance.share(ShareParams(files: [XFile(origen, mimeType: mimeTypeSticker(origen))]));
    } catch (e, st) {
      Telemetry.error('ShareSticker', 'No se pudo compartir', e, st);
      messenger.showSnackBar(const SnackBar(content: Text("No se pudo compartir el sticker")));
    }
  }

  Future<void> _copiarAOtroPack() async {
    Telemetry.tap('sticker.copy');
    final messenger = ScaffoldMessenger.of(context);
    final destinos = packsDestinoParaCopia(packs, widget.pack);
    if (destinos.isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text("No hay otro pack del mismo tipo con hueco")));
      return;
    }
    final elegido = await showDialog<StickerPack>(context: context, builder: (_) => DialogoCopiarStickerAPack(destinos));
    if (elegido == null) return;
    try {
      final nuevo = await copiarStickerAPack(widget.pack.stickers[widget.index], elegido, packsDir);
      if (nuevo == null) {
        messenger.showSnackBar(const SnackBar(content: Text("No se pudo copiar el sticker")));
        return;
      }
      elegido.onEdit();
      savePacks(packs);
      homeState?.update();
      messenger.showSnackBar(SnackBar(content: Text("Copiado a «${elegido.title}»")));
      if (mounted) Navigator.of(context).pop();
    } catch (e, st) {
      Telemetry.error('CopySticker', 'No se pudo copiar', e, st);
      messenger.showSnackBar(const SnackBar(content: Text("No se pudo copiar el sticker")));
    }
  }

  void _mover(int destino) {
    Telemetry.tap('sticker.move');
    moverSticker(widget.pack.stickers, widget.index, destino);
    widget.pack.onEdit();
    Navigator.of(context).pop();
  }

  String? validator(String? value) {
    if (value == null || value.isEmpty) {
      return AppLocalizations.of(context)!.pleaseProvideAtLeastOneEmoji;
    } else if (value.characters.length > 3) {
      return AppLocalizations.of(context)!.pleaseProvideAtmost3Emojis;
    }
    final emojiRegex = RegExp(
        r"(\u00a9|\u00ae|[\u2000-\u3300]|\ud83c[\ud000-\udfff]|\ud83d[\ud000-\udfff]|\ud83e[\ud000-\udfff])");
    for (final char in value.characters) {
      if (emojiRegex.allMatches(char).isEmpty) {
        return AppLocalizations.of(context)!.pleaseEnterOnlyEmojis;
      }
    }
    return null;
  }
}

/// Pregunta si se quiere borrar el sticker (devuelve true al confirmar).
class ConfirmarBorradoStickerDialog extends StatelessWidget {
  const ConfirmarBorradoStickerDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return AlertDialog(
      title: const Text("¿Borrar este sticker?"),
      content: const Text("Se eliminará del pack y no se podrá recuperar."),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(l.cancel)),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l.delete),
        ),
      ],
    );
  }
}

/// Mueve el elemento de [desde] a la posición [hasta]. Devuelve false si algún índice no es válido.
bool moverSticker<T>(List<T> lista, int desde, int hasta) {
  if (desde < 0 || desde >= lista.length || hasta < 0 || hasta >= lista.length) return false;
  if (desde == hasta) return true;
  lista.insert(hasta, lista.removeAt(desde));
  return true;
}

/// Copia el sticker [index] como icono del pack. Devuelve false si el archivo no existe o falla la copia.
bool usarStickerComoIcono(StickerPack pack, int index) {
  if (index < 0 || index >= pack.stickers.length) return false;
  final origen = pack.stickers[index].source;
  if (!File(origen).existsSync()) return false;
  try {
    pack.setTray(origen);
    return true;
  } on Exception catch (e, st) {
    Telemetry.error('TrayIcon', 'No se pudo fijar el icono', e, st);
    return false;
  }
}

/// Tipo MIME de un fichero de sticker según su extensión (por defecto WebP).
String mimeTypeSticker(String ruta) {
  switch (ruta.split('.').last.toLowerCase()) {
    case 'png':
      return 'image/png';
    case 'gif':
      return 'image/gif';
    case 'jpg':
    case 'jpeg':
      return 'image/jpeg';
    default:
      return 'image/webp';
  }
}
