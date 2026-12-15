import 'dart:io';

import 'package:flutter/material.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/default_page.dart';
import 'package:stickers/src/util.dart';
import 'package:stickers/src/widgets/crop_aspect_ratio_selector.dart';
import 'package:stickers/src/widgets/crop_view.dart';

class CropPage extends StatefulWidget {
  final StickerPack pack;
  final int index;
  final String imagePath;
  final bool returnCrop;

  const CropPage({
    required this.pack,
    required this.index,
    required this.imagePath,
    this.returnCrop = false,
    super.key,
  });

  static const routeName = "/crop";

  @override
  State<CropPage> createState() => _CropPageState();
}

class _CropPageState extends State<CropPage> {
  late final _image = FileImage(File(widget.imagePath));
  late final _imageListener = ImageStreamListener(_onImage, onError: _onImageError);
  ImageStream? _imageStream;

  /// Size of the image in pixels, once it's loaded.
  Size? _imageSize;

  /// Clockwise, and not limited to a full turn.
  int _quarterTurns = 0;

  /// As fractions of the rotated image.
  Rect _crop = const Rect.fromLTRB(0, 0, 1, 1);

  bool _saving = false;
  late final bool _isSupported = isSupportedImage(widget.imagePath);

  @override
  void initState() {
    super.initState();
    if (_isSupported) {
      _imageStream = _image.resolve(ImageConfiguration.empty)..addListener(_imageListener);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showUnsupported());
    }
  }

  Future<void> _showUnsupported() async {
    if (!mounted) return;
    await showUnsupportedFormatDialog(context);
    if (mounted) Navigator.of(context).pop();
  }

  void _onImage(ImageInfo info, bool synchronousCall) {
    final size = Size(info.image.width.toDouble(), info.image.height.toDouble());
    info.dispose();
    // Animated images call this for each frame.
    if (size == _imageSize) return;
    _imageSize = size;
    if (!synchronousCall) setState(() {});
  }

  void _onImageError(Object error, StackTrace? stackTrace) {
    debugPrint("Couldn't load ${widget.imagePath}: $error");
    if (_imageSize == null) _showUnsupported();
  }

  @override
  void dispose() {
    _imageStream?.removeListener(_imageListener);
    super.dispose();
  }

  void _rotate(int quarterTurns) {
    setState(() {
      _quarterTurns += quarterTurns;
      if (_aspectRatio != null) _aspectRatio = 1 / _aspectRatio!;
    });
  }

  double? _aspectRatio = settings.defaultAspectRatio.value;
  bool _stretch = settings.defaultStretch.value;

  @override
  Widget build(BuildContext context) {
    if (!_isSupported) {
      return const Scaffold(body: SizedBox.expand());
    }
    return DefaultActivity(
      appBar: AppBar(
        title: Text(AppLocalizations.of(context)!.cropYourSticker),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Container(
                // The clip and empty BoxDecoration is intentional, sometimes the done button doesn't appear otherwise
                // See: https://github.com/lolocomotive/stickers/issues/1
                clipBehavior: Clip.antiAlias,
                decoration: const BoxDecoration(),
                child: _imageSize == null
                    ? const Center(child: CircularProgressIndicator())
                    : CropView(
                        contentSize: _imageSize!,
                        quarterTurns: _quarterTurns,
                        aspectRatio: _aspectRatio,
                        showChecker: true,
                        onCropChanged: (crop) => _crop = crop,
                        child: Image(image: _image, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
                      ),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      tooltip: AppLocalizations.of(context)!.rotateLeft,
                      onPressed: () => _rotate(-1),
                      icon: Icon(Icons.rotate_left),
                    ),
                    IconButton(
                      tooltip: AppLocalizations.of(context)!.rotateRight,
                      onPressed: () => _rotate(1),
                      icon: Icon(Icons.rotate_right),
                    ),
                  ],
                ),
                SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CropAspectRatioSelector(
                        aspectRatio: _aspectRatio,
                        onChanged: (v) {
                          setState(() {
                            _aspectRatio = v;
                          });
                        },
                      ),
                      SizedBox(
                        height: 4,
                      ),
                      SegmentedButton<bool>(
                        multiSelectionEnabled: false,
                        emptySelectionAllowed: false,
                        showSelectedIcon: false,
                        onSelectionChanged: (value) {
                          setState(() {
                            _stretch = value.first;
                          });
                        },
                        segments: [
                          ButtonSegment(
                            value: false,
                            icon: Icon(Icons.fit_screen),
                            label: Text(AppLocalizations.of(context)!.fit),
                          ),
                          ButtonSegment(
                            value: true,
                            icon: Icon(Icons.fullscreen),
                            label: Text(AppLocalizations.of(context)!.stretch),
                          ),
                        ],
                        selected: {_stretch},
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      child: FilledButton(
                        onPressed: _saving || _imageSize == null ? null : _onDone,
                        child: Text(
                          widget.returnCrop
                              ? AppLocalizations.of(context)!.saveCrop
                              : AppLocalizations.of(context)!.done,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _onDone() async {
    if (_saving) return;
    final size = _quarterTurns.isEven ? _imageSize! : _imageSize!.flipped;
    // Whole pixels, so that rounding can't put the crop outside of the image.
    final crop = Rect.fromLTRB(
      (_crop.left * size.width).roundToDouble(),
      (_crop.top * size.height).roundToDouble(),
      (_crop.right * size.width).roundToDouble(),
      (_crop.bottom * size.height).roundToDouble(),
    );
    setState(() => _saving = true);
    try {
      final cropped = await cropStickerFile(
        crop,
        widget.imagePath,
        _quarterTurns % 4 * 90.0,
        stretch: _stretch,
        lossless: true,
      );
      if (!mounted) return;
      final output = await saveTemp(cropped, "png");
      final Object? result;
      try {
        if (!mounted) return;
        result = await Navigator.of(context).pushNamed(
          "/edit",
          arguments: EditArguments(
            pack: widget.pack,
            index: widget.index,
            mediaPath: output.path,
            returnResult: widget.returnCrop,
          ),
        );
      } finally {
        // The editor copies what it keeps.
        await output.delete();
      }
      if (widget.returnCrop && mounted && result != null) {
        Navigator.of(context).pop(result);
      }
    } catch (error) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) =>
            ErrorDialog(title: AppLocalizations.of(context)!.couldntExportSticker, message: error.toString()),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

enum StickerMediaType {
  video,
  picture,
}

class EditArguments {
  StickerPack pack;

  // trayIndex is the tray icon
  int index;
  String? mediaPath;
  StickerMediaType type;
  String? editorData;
  bool returnResult;

  /// The sound of a new sticker.
  String? sound;

  EditArguments({
    required this.pack,
    required this.index,
    this.mediaPath,
    this.editorData,
    this.type = StickerMediaType.picture,
    this.returnResult = false,
    this.sound,
  });
}
