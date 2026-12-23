import 'package:flutter/material.dart';
import 'package:share_handler/share_handler.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/data/storage.dart';
import 'package:stickers/src/dialogs/create_pack_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/crop_page.dart';
import 'package:stickers/src/pages/default_page.dart';
import 'package:stickers/src/pages/video_crop_page.dart';
import 'package:stickers/src/util.dart';
import 'package:stickers/src/widgets/sticker_pack_preview_card.dart';

class SelectPackPage extends StatefulWidget {
  final SharedMedia media;

  const SelectPackPage(this.media, {super.key});

  static const routeName = "/selectPack";

  @override
  State<SelectPackPage> createState() => _SelectPackPageState();
}

class _SelectPackPageState extends State<SelectPackPage> {
  late final SharedAttachment _attachment = widget.media.attachments!.first!;

  /// GIFs can be added to both types of packs, but only their first frame to static ones.
  late final bool _isGif = isGif(_attachment.path);
  late final bool _isVideo = _attachment.type == SharedAttachmentType.video || isSupportedVideo(_attachment.path);

  bool _canAddTo(StickerPack pack) => pack.stickers.length < 30 && (_isGif || pack.animated == _isVideo);

  @override
  void dispose() {
    // The shared file has been made into a sticker, or the user gave up.
    deleteTemporaryFile(widget.media.attachments?.firstOrNull?.path);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DefaultSliverActivity(
      fab: FloatingActionButton(
        onPressed: () {
          showDialog(context: context, builder: (_) => CreatePackDialog(packs, animated: _isVideo || _isGif)).then(
            (_) {
              savePacks(packs);
              if (mounted) setState(() {});
            },
          );
        },
        child: const Icon(Icons.add),
      ),
      title: AppLocalizations.of(context)!.selectStickerPack,
      child: ListView.separated(
        separatorBuilder: (context, index) => Container(),
        itemBuilder: (context, index) {
          final disabled = !_canAddTo(packs[index]);
          return Stack(
            children: [
// dart format off
              ColorFiltered(
                colorFilter: disabled
                    ? ColorFilter.matrix(<double>[
                        0.2126,
                        0.7152,
                        0.0722,
                        0,
                        0,
                        0.2126,
                        0.7152,
                        0.0722,
                        0,
                        0,
                        0.2126,
                        0.7152,
                        0.0722,
                        0,
                        0,
                        0,
                        0,
                        0,
                        1,
                        0
                      ])
                    : ColorFilter.matrix(<double>[1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0]),
                child: IgnorePointer(
                  child: StickerPackPreviewCard(packs[index], () {
                    setState(() {});
                  }),
                ),
              ),
// dart format on
              Positioned(
                top: 0,
                bottom: 0,
                left: 0,
                right: 0,
                child: GestureDetector(
                  onTap: disabled
                      ? null
                      : () {
                          final pack = packs[index];
                          Navigator.pushNamed(
                            context,
                            pack.animated ? VideoCropPage.routeName : CropPage.routeName,
                            arguments: EditArguments(
                              pack: pack,
                              index: pack.stickers.length,
                              mediaPath: _attachment.path,
                            ),
                          ).then(
                            (_) {
                              if (!context.mounted) return;
                              final navigator = Navigator.of(context);
                              if (!closeRoute(context)) return;
                              navigator.pushNamed("/");
                              navigator.pushNamed("/pack", arguments: pack);
                            },
                          );
                        },
                ),
              ),
            ],
          );
        },
        itemCount: packs.length,
      ),
    );
  }
}
