import 'package:stickers/src/telemetry/telemetry.dart';
import 'dart:io';

import 'package:animations/animations.dart';
import 'package:flutter/material.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/checker_painter.dart';
import 'package:stickers/src/constants.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/delete_confirm_dialog.dart';
import 'package:stickers/src/dialogs/edit_pack_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/mejoras/deshacer_borrado_pack.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';
import 'package:stickers/src/pages/sticker_pack_page.dart';

class StickerPackPreviewCard extends StatefulWidget {
  final StickerPack pack;
  final Function deleteCallback;

  const StickerPackPreviewCard(this.pack, this.deleteCallback, {super.key});

  @override
  State<StickerPackPreviewCard> createState() => _StickerPackPreviewCardState();
}

class _StickerPackPreviewCardState extends State<StickerPackPreviewCard> {
  bool _resumen = false;
  bool _duplicar = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      final r = MejorasFlags.isEnabled(prefs, MejorasFlags.resumenStickersEnPacks);
      final d = MejorasFlags.isEnabled(prefs, MejorasFlags.duplicarPackFlag);
      if (r || d) {
        setState(() {
          _resumen = r;
          _duplicar = d;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final Color surface = ElevationOverlay.applySurfaceTint(
      Theme.of(context).colorScheme.surface,
      Theme.of(context).colorScheme.primary,
      2,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: OpenContainer(
        closedColor: surface,
        openColor: Theme.of(context).colorScheme.surface,
        middleColor: surface,
        closedShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        closedBuilder: (context, action) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              title: Text(widget.pack.title),
              subtitle: Opacity(
                opacity: .8,
                child: _resumen
                    ? Text("${widget.pack.author}\n${resumenStickers(widget.pack.stickers.length)}")
                    : Text(widget.pack.author),
              ),
              leading: widget.pack.stickers.isEmpty
                  ? null
                  : Container(
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(24), boxShadow: [
                        BoxShadow(
                          offset: Offset(1, 1),
                          blurRadius: 3,
                          color: Theme.of(context).brightness == Brightness.light ? Colors.black26 : Colors.black12,
                        )
                      ]),
                      clipBehavior: Clip.antiAlias,
                      child: CustomPaint(
                        painter: CheckerPainter(context),
                        child: Image.file(
                          File(widget.pack.trayIcon ?? widget.pack.stickers.first.source),
                        ),
                      ),
                    ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_duplicar)
                    IconButton(
                      tooltip: "Duplicar pack",
                      icon: const Icon(Icons.copy),
                      onPressed: () async {
                        Telemetry.tap('card.duplicate');
                        final messenger = ScaffoldMessenger.of(context);
                        try {
                          final copia = await Telemetry.measure('duplicate_pack', () => duplicarPack(widget.pack, packsDir));
                          packs.add(copia);
                          savePacks(packs);
                          widget.deleteCallback();
                          messenger.showSnackBar(SnackBar(content: Text("Creada «${copia.title}»")));
                        } catch (e, st) {
                          Telemetry.error('DuplicatePack', 'No se pudo duplicar', e, st);
                          messenger.showSnackBar(const SnackBar(content: Text("No se pudo duplicar el pack")));
                        }
                      },
                    ),
                  IconButton(
                      tooltip: AppLocalizations.of(context)!.edit,
                      icon: const Icon(Icons.edit),
                      onPressed: () {
                        Telemetry.tap('card.edit');
                        showDialog(context: context, builder: (context) => EditPackDialog(widget.pack)).then(
                          (_) => setState(() {}),
                        );
                      }),
                  IconButton(
                    tooltip: AppLocalizations.of(context)!.delete,
                    icon: const Icon(Icons.delete),
                    onPressed: () {
                      Telemetry.tap('card.delete');
                      showDialog<bool>(context: context, builder: (context) => DeleteConfirmDialog(widget.pack.title))
                          .then(
                        (value) async {
                          if (value == true) {
                            Telemetry.event('pack_deleted', {'stickers': widget.pack.stickers.length});
                            final prefs = await SharedPreferences.getInstance();
                            if (MejorasFlags.isEnabled(prefs, MejorasFlags.deshacerBorradoPack) && context.mounted) {
                              borrarPackConDeshacer(
                                messenger: ScaffoldMessenger.of(context),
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
                            Directory("$packsDir/${widget.pack.id}").delete(recursive: true);
                            savePacks(packs);
                          }
                        },
                      );
                    },
                  ),
                ],
              ),
            ),
            Container(
              height: 100,
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: ListView.builder(
                shrinkWrap: true,
                scrollDirection: Axis.horizontal,
                itemBuilder: (context, index) {
                  var sticker = widget.pack.stickers[index];
                  return Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Container(
                      width: 84,
                      height: 84,
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(defaultBorderRadius), boxShadow: [
                        BoxShadow(
                          offset: Offset(1, 1),
                          blurRadius: 3,
                          color: Theme.of(context).brightness == Brightness.light ? Colors.black26 : Colors.black12,
                        )
                      ]),
                      clipBehavior: Clip.antiAlias,
                      child: CustomPaint(
                        painter: CheckerPainter(context),
                        child: Image.file(
                          File(sticker.source),
                        ),
                      ),
                    ),
                  );
                },
                itemCount: widget.pack.stickers.length,
              ),
            ),
          ],
        ),
        openBuilder: (BuildContext context, void Function({Object? returnValue}) action) =>
            StickerPackPage(widget.pack, widget.deleteCallback),
      ),
    );
  }
}

/// Resumen del número de stickers de un pack (WhatsApp exige entre 3 y 30).
String resumenStickers(int total) {
  if (total == 0) return "Sin stickers · faltan 3 para WhatsApp";
  final s = total == 1 ? "1 sticker" : "$total stickers";
  if (total < 3) return "$s · faltan ${3 - total} para WhatsApp";
  if (total >= 30) return "$s · pack completo";
  return "$s de 30";
}
