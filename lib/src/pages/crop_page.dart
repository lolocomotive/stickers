import 'package:stickers/src/telemetry/telemetry.dart';
import 'dart:io';
import 'dart:math';

import 'package:extended_image/extended_image.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/mejoras/ejecutor_unico.dart';
import 'package:stickers/src/mejoras/mejoras_flags.dart';
import 'package:stickers/src/mejoras/recorte_sin_perdidas.dart';
import 'package:flutter/services.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/checker_painter.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/pages/default_page.dart';

class CropPage extends StatefulWidget {
  final StickerPack pack;
  final int index;
  final String imagePath;
  final GlobalKey<ExtendedImageEditorState> editorKey = GlobalKey<ExtendedImageEditorState>();

  CropPage({
    required this.pack,
    required this.index,
    required this.imagePath,
    super.key,
  });

  static const routeName = "/crop";

  @override
  State<CropPage> createState() => _CropPageState();
}

class _CropPageState extends State<CropPage> with TickerProviderStateMixin {
  late final AnimationController _maskColorController;
  final ImageEditorController _editorController = ImageEditorController();

  bool _previousPtrVal = false;
  bool _conProgreso = false;
  bool _procesando = false;
  final _ejecutor = EjecutorUnico();

  @override
  void initState() {
    super.initState();
    _maskColorController = AnimationController(vsync: this);
    Tween<double> tween = Tween(begin: 0.0, end: 1.0);
    Animation anim = CurvedAnimation(
        parent: _maskColorController, curve: Curves.ease, reverseCurve: Curves.ease);
    anim.drive(tween);
    _maskColorController.addListener(_animationListener);
    SharedPreferences.getInstance().then((prefs) {
      final activo = MejorasFlags.isEnabled(prefs, MejorasFlags.recorteConProgreso);
      if (mounted && activo) setState(() => _conProgreso = activo);
    });
  }

  void _animationListener() {
    setState(() {});
  }

  @override
  void dispose() {
    super.dispose();
    _maskColorController.removeListener(_animationListener);
    _maskColorController.dispose();
  }

  Future<void> _recortar(ExtendedImageEditorState state) async {
    final prefs = await SharedPreferences.getInstance();
    final sinPerdidas = MejorasFlags.isEnabled(prefs, MejorasFlags.recorteSinPerdidas);
    final cropped = await cropSticker(state.getCropRect()!, state.rawImageData, widget.pack, widget.index,
        _editorController.rotateDegrees,
        shape: _shape, formatoSalida: formatoIntermedioRecorte(sinPerdidas));
    final output = await saveTemp(cropped, extension: extensionIntermedioRecorte(sinPerdidas));
    if (!mounted) return;
    Navigator.of(context).pushNamed(
      "/edit",
      arguments: EditArguments(pack: widget.pack, index: widget.index, mediaPath: output.path),
    );
  }

  double? _aspectRatio;
  CropShape _shape = CropShape.rectangle;

  @override
  Widget build(BuildContext context) {
    return DefaultActivity(
      appBar: AppBar(
        title: Text(AppLocalizations.of(context)!.cropYourSticker),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          //TODO make loading less abrupt
          children: [
            Expanded(
              child: Container(
                // The clip and empty BoxDecoration is intentional, sometimes the done button doesn't appear otherwise
                // See: https://github.com/lolocomotive/stickers/issues/1
                clipBehavior: Clip.antiAlias,
                decoration: const BoxDecoration(),
                child: ExtendedImage.file(
                  File(widget.imagePath),
                  fit: BoxFit.contain,
                  beforePaintImage: (canvas, rect, image, paint) {
                    CheckerPainter.checkerPainter(canvas, rect, context);
                    return false;
                  },
                  mode: ExtendedImageMode.editor,
                  extendedImageEditorKey: widget.editorKey,
                  cacheRawData: true,
                  initEditorConfigHandler: (state) {
                    return EditorConfig(
                      editorMaskColorHandler: (ctx, pointerDown) {
                        if (_previousPtrVal && !pointerDown) {
                          _maskColorController.animateTo(1, duration: Duration(milliseconds: 150));
                        }
                        if (!_previousPtrVal && pointerDown) {
                          _maskColorController.animateTo(0, duration: Duration(milliseconds: 150));
                        }
                        _previousPtrVal = pointerDown;
                        return Color.lerp(
                          Theme.of(context).colorScheme.surface.withAlpha(50),
                          Theme.of(context).colorScheme.surface.withAlpha(200),
                          _maskColorController.value,
                        )!;
                      },
                      animationCurve: Curves.ease,
                      tickerDuration: Duration(),
                      lineHeight: 3,
                      lineColor: Theme.of(context).colorScheme.primary.withAlpha(100),
                      animationDuration: const Duration(milliseconds: 400),
                      maxScale: double.infinity,
                      cropRectPadding: const EdgeInsets.all(40.0),
                      hitTestSize: 80.0,
                      cropAspectRatio: _aspectRatio,
                      cornerColor: Theme.of(context).colorScheme.primary,
                      cornerSize: const Size(30, 5),
                      controller: _editorController,
                    );
                  },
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
                      onPressed: () {
                        Telemetry.tap('crop.rotate_left');
                        _editorController.rotate(degree: -90, animation: true);
                      },
                      icon: Icon(Icons.rotate_left),
                    ),
                    IconButton(
                      onPressed: () {
                        Telemetry.tap('crop.rotate_right');
                        _editorController.rotate(degree: 90, animation: true);
                      },
                      icon: Icon(Icons.rotate_right),
                    ),
                  ],
                ),
                SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: SegmentedButton<CropShape>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: CropShape.rectangle,
                        icon: Icon(Icons.crop_square, size: 16),
                        label: Text("Rectángulo", style: TextStyle(fontSize: 11)),
                      ),
                      ButtonSegment(
                        value: CropShape.circle,
                        icon: Icon(Icons.circle_outlined, size: 16),
                        label: Text("Círculo", style: TextStyle(fontSize: 11)),
                      ),
                      ButtonSegment(
                        value: CropShape.roundedRect,
                        icon: Icon(Icons.rounded_corner, size: 16),
                        label: Text("Redondeado", style: TextStyle(fontSize: 11)),
                      ),
                    ],
                    selected: {_shape},
                    onSelectionChanged: (set) {
                      Telemetry.tap('crop.shape', {'detail': set.first.name});setState(() {
                        _shape = set.first;
                        if (_shape == CropShape.circle) {
                          _aspectRatio = 1.0;
                        }
                        HapticFeedback.lightImpact();
                      });
                    },
                  ),
                ),
                if (_shape != CropShape.circle) ...[
                  SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16.0),
                    child: SegmentedButton<double>(
                      showSelectedIcon: false,
                      emptySelectionAllowed: true,
                      multiSelectionEnabled: false,
                      segments: [
                        ButtonSegment(
                            value: 16 / 9,
                            icon: Column(children: [
                              Icon(Icons.crop_16_9),
                              Text(
                                "16:9",
                                style: TextStyle(fontSize: 10),
                              )
                            ])),
                        ButtonSegment(
                            value: 3 / 2,
                            icon: Column(children: [
                              Icon(Icons.crop_3_2),
                              Text(
                                "3:2",
                                style: TextStyle(fontSize: 10),
                              )
                            ])),
                        ButtonSegment(
                            value: 1,
                            icon: Column(children: [
                              Icon(Icons.crop_din),
                              Text(
                                "1:1",
                                style: TextStyle(fontSize: 10),
                              )
                            ])),
                        ButtonSegment(
                            value: 2 / 3,
                            icon: Column(children: [
                              Transform.rotate(
                                angle: pi / 2,
                                child: Icon(Icons.crop_3_2),
                              ),
                              Text(
                                "2:3",
                                style: TextStyle(fontSize: 10),
                              )
                            ])),
                        ButtonSegment(
                            value: 9 / 16,
                            icon: Column(children: [
                              Transform.rotate(
                                angle: pi / 2,
                                child: Icon(Icons.crop_16_9),
                              ),
                              Text(
                                "9:16",
                                style: TextStyle(fontSize: 10),
                              )
                            ])),
                      ],
                      selected: {_aspectRatio == null ? 0 : _aspectRatio!},
                      onSelectionChanged: (v) {
                        Telemetry.tap('crop.ratio', {'detail': v.firstOrNull?.toStringAsFixed(2) ?? 'libre'});setState(() {
                          _aspectRatio = v.firstOrNull;
                          HapticFeedback.lightImpact();
                        });
                      },
                    ),
                  ),
                ],
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      child: FilledButton(
                        onPressed: _procesando
                            ? null
                            : () async {
                          Telemetry.tap('crop.done', {'detail': _shape.name});
                          final state = widget.editorKey.currentState!;
                          if (state.getCropRect()!.height < .5 || state.getCropRect()!.width < .5) {
                            Telemetry.event('crop_too_small');
                            showDialog(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                      title: Text(AppLocalizations.of(context)!.cropTooSmall),
                                      content:
                                          Text(AppLocalizations.of(context)!.cropTooSmallDetails),
                                      actions: [
                                        TextButton(
                                            onPressed: () => Navigator.of(context).pop(),
                                            child: Text("Okay 💗")),
                                        FilledButton(
                                            onPressed: () => Navigator.of(context).pop(),
                                            child: Text("Yay 💗")),
                                      ],
                                    ));
                            return;
                          }
                          if (!_conProgreso) {
                            await _recortar(state);
                            return;
                          }
                          await _ejecutor.ejecutar(() async {
                            if (mounted) setState(() => _procesando = true);
                            try {
                              await _recortar(state);
                            } catch (e, st) {
                              Telemetry.error('Crop', 'No se pudo recortar', e, st);
                              if (context.mounted) {
                                showDialog(
                                  context: context,
                                  builder: (_) => ErrorDialog(
                                    title: AppLocalizations.of(context)!.couldntLoadMedia,
                                    message: e.toString(),
                                  ),
                                );
                              }
                            } finally {
                              if (mounted) setState(() => _procesando = false);
                            }
                          });
                        },
                        child: _procesando
                            ? SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Theme.of(context).colorScheme.onPrimary))
                            : Text(AppLocalizations.of(context)!.done),
                      ),
                    ),
                  ],
                )
              ],
            ),
          ],
        ),
      ),
    );
  }
}

enum MediaType {
  video,
  picture,
}

class EditArguments {
  StickerPack pack;

  // Index 30 is tray icon
  int index;
  String mediaPath;
  MediaType type;
  String fitMode;

  EditArguments({
    required this.pack,
    required this.index,
    required this.mediaPath,
    this.type = MediaType.picture,
    this.fitMode = 'fit',
  });
}
