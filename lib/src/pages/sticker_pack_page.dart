import 'package:stickers/src/telemetry/telemetry.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/checker_painter.dart';
import 'package:stickers/src/constants.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/delete_confirm_dialog.dart';
import 'package:stickers/src/mejoras/deshacer_borrado_pack.dart';
import 'package:stickers/src/dialogs/edit_pack_dialog.dart';
import 'package:stickers/src/dialogs/edit_sticker_dialog.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/src/media_router.dart';
import 'package:stickers/src/mejoras/anadir_varios_stickers.dart';
import 'package:stickers/src/mejoras/exportar_pack_robusto.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';
import 'package:stickers/src/pages/default_page.dart';
import 'package:stickers/src/util.dart';

class StickerPackPage extends StatefulWidget {
  final StickerPack pack;
  final Function deleteCallback;

  const StickerPackPage(this.pack, this.deleteCallback, {super.key});

  static const routeName = "/pack";

  @override
  State<StickerPackPage> createState() => StickerPackPageState();
}

class StickerPackPageState extends State<StickerPackPage> {
  bool _miniaturasResilientes = false;
  bool _etiquetasAccesibles = false;
  bool _anadirVarios = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      final activo = MejorasFlags.isEnabled(prefs, MejorasFlags.miniaturasResilientes);
      final etiquetas = MejorasFlags.isEnabled(prefs, MejorasFlags.etiquetasStickersAccesibles);
      _anadirVarios = MejorasFlags.isEnabled(prefs, MejorasFlags.anadirVariosStickers);
      if (mounted && (activo || etiquetas)) {
        setState(() {
          _miniaturasResilientes = activo;
          _etiquetasAccesibles = etiquetas;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        children: [
          Expanded(
            child: DefaultSliverActivity(
              actions: [
                IconButton(
                  tooltip: AppLocalizations.of(context)!.edit,
                  onPressed: () {
                    Telemetry.tap('pack.edit');
                    showDialog(context: context, builder: (context) => EditPackDialog(widget.pack))
                        .then((value) => setState(() {}));
                  },
                  icon: const Icon(Icons.edit),
                ),
                IconButton(
                  tooltip: AppLocalizations.of(context)!.delete,
                  onPressed: () {
                    Telemetry.tap('pack.delete');
                    showDialog<bool>(
                        context: context,
                        builder: (context) => DeleteConfirmDialog(widget.pack.title)).then(
                      (value) async {
                        if (value == true) {
                          Telemetry.event('pack_deleted', {'stickers': widget.pack.stickers.length});
                          final prefs = await SharedPreferences.getInstance();
                          if (MejorasFlags.isEnabled(prefs, MejorasFlags.deshacerBorradoPack) && context.mounted) {
                            final messenger = ScaffoldMessenger.of(context);
                            Navigator.of(context).pop();
                            borrarPackConDeshacer(
                              messenger: messenger,
                              lista: packs,
                              pack: widget.pack,
                              directorio: "$packsDir/${widget.pack.id}",
                              guardar: () => savePacks(packs),
                              refrescar: () => widget.deleteCallback(),
                            );
                            return;
                          }
                          packs.remove(widget.pack);
                          widget.deleteCallback();
                          if (context.mounted) {
                            Navigator.of(context).pop();
                          }
                          Directory("$packsDir/${widget.pack.id}").delete(recursive: true);
                          savePacks(packs);
                        }
                      },
                    );
                  },
                  icon: const Icon(Icons.delete),
                ),
              ],
              title: widget.pack.title,
              child: Padding(
                padding: const EdgeInsets.all(8.0),
                child: GridView.builder(
                    itemCount: widget.pack.stickers.length + 1,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: colCount(MediaQuery.of(context).size.width),
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                    ),
                    itemBuilder: (context, index) {
                      if (index == widget.pack.stickers.length) {
                        bool disabled = widget.pack.stickers.length >= 30;
                        final addTile = Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: disabled ? Colors.grey : Theme.of(context).colorScheme.primary,
                              width: 2,
                            ),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(24),
                            onTap: disabled ? null : () => _createSticker(index),
                            child: Icon(
                              Icons.add,
                              size: 40,
                              color: disabled ? Colors.grey : Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        );
                        if (!_etiquetasAccesibles) return addTile;
                        return Semantics(
                          button: true,
                          enabled: !disabled,
                          label: etiquetaAnadirSticker(widget.pack.stickers.length),
                          excludeSemantics: true,
                          onTap: disabled ? null : () => _createSticker(index),
                          child: addTile,
                        );
                      }
                      final tile = Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                          color: Color.lerp(Theme.of(context).colorScheme.primary,
                              Theme.of(context).colorScheme.surface, .7),
                          boxShadow: [
                            BoxShadow(
                              offset: Offset(1, 1),
                              blurRadius: 3,
                              color: Theme.of(context).brightness == Brightness.light
                                  ? Colors.black26
                                  : Colors.black12,
                            )
                          ],
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: index >= widget.pack.stickers.length
                            ? null
                            : CustomPaint(
                                painter: CheckerPainter(context),
                                child: GestureDetector(
                                  child: Image.file(
                                    File(widget.pack.stickers[index].source),
                                    errorBuilder: _miniaturasResilientes
                                        ? (context, error, stackTrace) =>
                                            const Center(child: Icon(Icons.broken_image, size: 40))
                                        : null,
                                  ),
                                  onTap: () {
                                    Telemetry.tap('pack.sticker');
                                    showDialog(
                                      context: context,
                                      builder: ((context) => EditStickerDialog(widget.pack, index)),
                                    ).then(
                                      (_) => setState(() {}),
                                    );
                                  },
                                ),
                              ),
                      );
                      if (!_etiquetasAccesibles) return tile;
                      return Semantics(
                        button: true,
                        label: etiquetaSticker(index, widget.pack.stickers.length),
                        excludeSemantics: true,
                        onTap: () {
                          showDialog(
                            context: context,
                            builder: ((context) => EditStickerDialog(widget.pack, index)),
                          ).then((_) => setState(() {}));
                        },
                        child: tile,
                      );
                    }),
              ),
            ),
          ),
          Material(
            child: Container(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              color: Theme.of(context).colorScheme.surface,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.pack.stickers.length < 3)
                    Opacity(
                      opacity: .7,
                      child: Text(
                        AppLocalizations.of(context)!.youNeedAtLeast3Stickers,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  if (widget.pack.stickers.length >= 30)
                    Opacity(
                      opacity: .7,
                      child: Text(
                        AppLocalizations.of(context)!.youCanTHaveMoreThan30Stickers,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  Row(
                    children: [
                      ElevatedButton.icon(
                        icon: Icon(Icons.share),
                        onPressed: () async {
                          Telemetry.tap('pack.export');
                          final prefs = await SharedPreferences.getInstance();
                          if (!MejorasFlags.isEnabled(prefs, MejorasFlags.exportarPackRobusto)) {
                            exportPack(widget.pack);
                            return;
                          }
                          if (!context.mounted) return;
                          final messenger = ScaffoldMessenger.of(context);
                          messenger.showSnackBar(const SnackBar(content: Text("Preparando la exportación…")));
                          final error = await exportarPackSeguro(widget.pack);
                          if (error == null) return;
                          messenger.hideCurrentSnackBar();
                          if (!context.mounted) return;
                          showDialog(
                            context: context,
                            builder: (_) => ErrorDialog(
                              title: "No se pudo exportar",
                              message: "Revisa que el pack tenga todos sus stickers y que haya espacio libre.",
                              details: error,
                            ),
                          );
                        },
                        label: Text(AppLocalizations.of(context)!.export),
                      ),
                      SizedBox(
                        width: 8,
                      ),
                      Expanded(
                        flex: 2,
                        child: FilledButton(
                          onPressed: widget.pack.stickers.length < 3
                              ? null
                              : () {
                                  Telemetry.tap('pack.whatsapp');
                                  sendToWhatsappWithErrorHandling(widget.pack, context);
                                },
                          child: Text(AppLocalizations.of(context)!.addToWhatsapp),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          )
        ],
      ),
    );
  }

  Future<void> _createSticker(int index) async {
    Telemetry.tap('pack.add_sticker');
    try {
      // Images, GIFs and videos alike: the router picks the right pipeline and pack type.
      final plazas = plazasLibres(widget.pack.stickers.length);
      if (_anadirVarios && plazas >= 2) {
        final medias = await ImagePicker().pickMultipleMedia(limit: plazas);
        if (medias.isEmpty || !mounted) return;
        final sel = recortarSeleccion(medias.map((m) => m.path).toList(), plazas);
        if (sel.omitidos > 0) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text("Se usarán las primeras ${sel.aceptados.length}; el pack admite 30")));
        }
        StickerPack? otro;
        await procesarLote(
          rutas: sel.aceptados,
          plazas: () => plazasLibres(widget.pack.stickers.length),
          anadir: (ruta) async {
            if (!mounted) return false;
            final t = await addMediaToPack(context, widget.pack, ruta);
            if (t != null && t != widget.pack) otro = t;
            if (mounted) setState(() {});
            return t != null;
          },
          continuarTrasFallo: (restantes) async {
            if (!mounted) return false;
            final r = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: Text("¿Seguir con las $restantes restantes?"),
                actions: [
                  TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text("Parar")),
                  FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text("Seguir")),
                ],
              ),
            );
            return r == true;
          },
        );
        homeState?.update();
        if (otro != null) {
          navigatorKey.currentState?.pushNamed(StickerPackPage.routeName, arguments: otro);
        }
        if (mounted) setState(() {});
        return;
      }
      final XFile? media = await ImagePicker().pickMedia();
      if (media == null) return;
      if (!mounted) return;
      final target = await addMediaToPack(context, widget.pack, media.path);
      if (target != null && target != widget.pack) {
        // The media needed another type of pack: show where it ended up.
        homeState?.update();
        navigatorKey.currentState?.pushNamed(StickerPackPage.routeName, arguments: target);
      }
      if (mounted) setState(() {});
    } on Exception catch (e, st) {
      Telemetry.error('PackPage', 'No se pudo añadir el sticker', e, st);
      if (mounted) {
        showDialog(
            context: context,
            builder: (context) {
              return ErrorDialog(
                title: AppLocalizations.of(context)!.couldntLoadMedia,
                message: e.toString(),
              );
            });
      }
    }
  }
}

/// Etiqueta de accesibilidad de un sticker (posición base 0 → "Sticker 1 de N").
String etiquetaSticker(int index, int total) => "Sticker ${index + 1} de $total. Toca para editar";

/// Etiqueta del botón de añadir sticker según cuántos hay ya (máximo 30).
String etiquetaAnadirSticker(int total) =>
    total >= 30 ? "Añadir sticker, no disponible: el pack ya tiene 30" : "Añadir sticker, $total de 30";
