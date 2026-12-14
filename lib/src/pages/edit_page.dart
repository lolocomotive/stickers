import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:math' hide log;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_editor/image_editor.dart';
import 'package:matrix_gesture_detector/matrix_gesture_detector.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/checker_painter.dart';
import 'package:stickers/src/data/editor_data.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker_render.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/confirm_leave_dialog.dart';
import 'package:stickers/src/dialogs/edit_text_dialog.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/dialogs/eyedropper_dialog.dart';
import 'package:stickers/src/fonts_api/fonts_registry.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/crop_page.dart';
import 'package:stickers/src/pages/default_page.dart';
import 'package:stickers/src/sound/sticker_playback.dart';
import 'package:stickers/src/video/common.dart';
import 'package:stickers/src/video/gif_transcoder.dart';
import 'package:stickers/src/video/overlay_encode.dart';
import 'package:stickers/src/widgets/draw_layer.dart';
import 'package:stickers/src/widgets/emoji_field.dart';
import 'package:stickers/src/widgets/sound_panel.dart';
import 'package:stickers/src/widgets/sticker_view.dart';
import 'package:stickers/src/widgets/text_layer.dart';
import 'package:whatsapp_stickers_plus/whatsapp_stickers.dart';
import 'package:vector_math/vector_math_64.dart' hide Colors;
import 'package:video_player/video_player.dart';

import '../util.dart';

class EditPage extends StatefulWidget {
  /// Path of the temporary image to edit
  final String? mediaPath;
  final StickerPack pack;
  final int index;
  final String? editorData;
  final bool returnResult;

  /// The sound of a new sticker. Existing ones keep theirs.
  final String? sound;

  const EditPage(
    this.pack,
    this.index,
    this.mediaType, {
    super.key,
    this.mediaPath,
    this.editorData,
    this.returnResult = false,
    this.sound,
  });

  static const routeName = "/edit";

  final StickerMediaType mediaType;

  @override
  State<EditPage> createState() => _EditPageState();
}

class _EditPageState extends State<EditPage> {
  late final File _source;
  Size imageSize = const Size(0, 0);
  bool _drawing = false;
  Color _brushColor = Colors.white;
  double _brushSize = 15;
  Offset _brushPos = Offset(0, 0);
  Color? _pickedColor;
  final Curve _curve = Curves.ease;
  final List<UndoEntry> _undo = [];

  /// Draw layers removed by the last clear, with their index, so the clear can be undone.
  List<(int, DrawLayer)>? _clearedLayers;
  final double maxWidth = 200;
  String? _message;
  double? _exportProgress;
  bool _isWebpVideo = false;

  final _playback = StickerPlayback();

  /// Keeps the state of the panel, like a recording, when the screen is rotated.
  final _soundPanelKey = GlobalKey();
  late String? _sound = _editsExistingSticker ? widget.pack.stickers[widget.index].sound : widget.sound;

  late final _emojis = TextEditingController(
    text: _editsExistingSticker ? widget.pack.stickers[widget.index].emojis.join() : "❤",
  );

  /// The sticker is 512x512 as opposed to the canvas, which is why we need a scale factor
  double scaleFactor = 0;

  /// The layers when the editor was opened, as they are saved.
  String? _initialLayers;
  final List<EditorLayer> _layers = [];

  Iterable<EditorText> get _texts => _layers.whereType<TextLayer>().map((layer) => layer.text);

  TextLayer? _currentTextLayer;

  @override
  void initState() {
    super.initState();
    _playback.isRecording.addListener(() => setState(() {}));
    final data = widget.editorData == null ? null : _loadEditorData(widget.editorData!);
    if (data != null) {
      _source = File(data.background);
      for (final layer in data.layers) {
        _layers.add(layer is TextLayer ? _createTextLayer(layer.text, openEditor: false) : layer);
      }
    } else {
      // Without usable editor data, the sticker itself is the background.
      _source = File(widget.mediaPath ?? widget.pack.stickers[widget.index].source);
    }
    _isWebpVideo = widget.mediaType == StickerMediaType.video &&
        _source.path.toLowerCase().endsWith('.webp');
    if (widget.mediaType == StickerMediaType.video && !_isWebpVideo) {
      final controller = VideoPlayerController.file(
        _source,
        viewType: VideoViewType.textureView,
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      _controller = controller;
      controller.setLooping(true);
      controller.setVolume(0);
      controller.initialize().then((_) {
        if (!mounted) return;
        _playback.video = controller;
        _loadSound();
        setState(() {});
      });
    } else {
      _loadSound();
    }
  }

  /// Plays the sound of a new sticker once, so that the user knows that there is one.
  void _loadSound() {
    if (_isInPack) _playback.setSound(_sound, play: !_editsExistingSticker);
  }

  /// Returns null when the saved data can't be used.
  EditorData? _loadEditorData(String path) {
    try {
      final data = EditorData.fromJson(jsonDecode(File(path).readAsStringSync()), _rbKey);
      if (!File(data.background).existsSync()) {
        throw FileSystemException("Background not found", data.background);
      }
      return data;
    } catch (e) {
      debugPrint("Couldn't load editor data $path: $e");
      return null;
    }
  }

  TextLayer _createTextLayer(EditorText text, {bool openEditor = true}) {
    return TextLayer(
      text,
      rbKey: _rbKey,
      openNextFrame: openEditor,
      onDelete: (layer) {
        _layers.remove(layer);
        if (_currentTextLayer == layer) _currentTextLayer = null;
        setState(() {});
      },
    );
  }

  /// Whether this edits a sticker already in the pack, which can be replaced.
  bool get _editsExistingSticker => !widget.returnResult && widget.index < widget.pack.stickers.length;

  /// Whether the sticker can't be changed now, because it's being exported or its sound is being recorded.
  bool get _isBusy => _exporting || _playback.isRecording.value;

  /// Tray icons have no sound or emojis, and neither do the stickers imported together.
  bool get _isInPack => !widget.returnResult && widget.index != trayIndex;

  Future<void> _setSound(String? path) async {
    setState(() => _sound = path);
    _playback.setSound(path, play: true);
  }

  @override
  void dispose() {
    _playback.dispose();
    _emojis.dispose();
    _controller?.dispose();
    super.dispose();
  }

  final GlobalKey _rbKey = GlobalKey();
  final GlobalKey _layersKey = GlobalKey();
  bool _exporting = false;
  VideoPlayerController? _controller;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) {
          return;
        }
        if (_exporting || _message != null) {
          return;
        }
        bool shouldPop = await showDialog<bool>(
              context: context,
              builder: (builderContext) => ConfirmLeaveDialog(),
            ) ??
            false;
        if (shouldPop && context.mounted) Navigator.of(context).pop();
      },
      child: Stack(
        children: [
          DefaultActivity(
        resizeToAvoidBottomInset: false,
        appBar: AppBar(
          title: Text(AppLocalizations.of(context)!.editYourSticker),
          actions: [
            if (_isInPack)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: EmojiField(controller: _emojis, isEnabled: !_isBusy),
              ),
          ],
        ),
        child: SafeArea(
          child: LayoutBuilder(builder: (context, constraints) {
            final isHorizontal = constraints.maxWidth > constraints.maxHeight;
            final double buttonSize = isHorizontal
                ? (min(constraints.maxHeight - 48, 500 - 12)) / (colors.length / 2)
                : min(constraints.maxWidth - 48, 500) / (colors.length / 2);

            final colorButtons = AnimatedCrossFade(
                sizeCurve: _curve,
                firstCurve: _curve,
                secondCurve: _curve,
                firstChild: Container(),
                secondChild: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: colors.getRange(0, (colors.length / 2).floor()).map((c) {
                        return ColorButton(
                          c,
                          size: buttonSize,
                          onTap: () => _setColor(c),
                          active: c == _brushColor,
                        );
                      }).toList(),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: colors
                          .getRange((colors.length / 2).floor() + 1, colors.length)
                          .map((c) => ColorButton(
                                c,
                                size: buttonSize,
                                onTap: () => _setColor(c),
                                active: c == _brushColor,
                              ))
                          .toList(),
                    ),
                    SizedBox(
                      height: 10,
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Row(
                        children: [
                          Container(
                            decoration: BoxDecoration(color: _brushColor, borderRadius: BorderRadius.circular(10)),
                            height: 7,
                            width: 7,
                          ),
                          Expanded(
                            child: Slider(
                                activeColor: _brushColor,
                                min: 7,
                                max: 150,
                                value: _brushSize,
                                onChanged: (value) {
                                  setState(() {
                                    _brushSize = value;
                                  });
                                }),
                          ),
                          Container(
                            decoration: BoxDecoration(color: _brushColor, borderRadius: BorderRadius.circular(25)),
                            height: 25,
                            width: 25,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                crossFadeState: _drawing ? CrossFadeState.showSecond : CrossFadeState.showFirst,
                duration: Duration(milliseconds: 200));

            final drawButton = AnimatedCrossFade(
                firstChild: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: _isBusy
                          ? null
                          : () {
                              // Its controls are hidden meanwhile.
                              _playback.stop();
                              setState(() {
                                _drawing = true;
                              });
                            },
                      label: Text(AppLocalizations.of(context)!.draw),
                      icon: Icon(Icons.draw),
                    ),
                  ],
                ),
                secondChild: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Theme(
                      data: ThemeData(
                        colorScheme:
                            ColorScheme.fromSeed(seedColor: Colors.green, brightness: Theme.of(context).brightness),
                      ),
                      child: FilledButton.icon(
                        onPressed: () {
                          setState(() {
                            _drawing = false;
                          });
                        },
                        label: Text(AppLocalizations.of(context)!.done),
                        icon: Icon(Icons.check),
                      ),
                    ),
                  ],
                ),
                crossFadeState: _drawing ? CrossFadeState.showSecond : CrossFadeState.showFirst,
                duration: Duration(milliseconds: 200));

            var editButtons = Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _isBusy ? null : _addText,
                      label: Text(AppLocalizations.of(context)!.addText),
                      icon: Icon(Icons.format_size),
                    ),
                  ),
                  SizedBox(width: 12),
                  Expanded(
                    child: drawButton,
                  ),
                ],
              ),
            );

            final imageDisplay = LayoutBuilder(builder: (context, constraints) {
              final newScaleFactor = constraints.biggest.width / 512;
              if (scaleFactor != newScaleFactor) {
                if (scaleFactor == 0) {
                  scaleFactor = newScaleFactor;
                  // We have to do this after loading from json
                  // We cannot do this in initState because scaleFactor cannot be defined there.
                  denormalizeTexts();
                  _initialLayers = jsonEncode(_normalizedLayers);
                } else {
                  // The canvas was resized, e.g. on rotation; texts are in canvas coordinates.
                  _scaleTexts(newScaleFactor / scaleFactor);
                  scaleFactor = newScaleFactor;
                }
                for (final layer in _layers) {
                  if (layer is DrawLayer) {
                    layer.painter.scaleFactor = scaleFactor;
                  }
                }
              }
              return Container(
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(24)),
                clipBehavior: Clip.antiAlias,
                child: RepaintBoundary(
                  key: _rbKey,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.start,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        color: Colors.black,
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: CustomPaint(
                            painter: CheckerPainter(context, sizeCallback: (size) {
                              if (imageSize != size) {
                                imageSize = size;

                                if (size.aspectRatio != 1) {
                                  // That should never happen
                                  print("Aspect ratio of sticker should be 1");
                                }
                                WidgetsBinding.instance.addPostFrameCallback(
                                  (timeStamp) => setState(() {}),
                                );
                              }
                            }),
                            child: MatrixGestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onGestureStart: onGestureStart,
                              onMatrixUpdate: (_, translationDeltaMatrix, scaleDeltaMatrix, rotationDeltaMatrix) =>
                                  onMatrixUpdate(translationDeltaMatrix, scaleDeltaMatrix, rotationDeltaMatrix),
                              child: Stack(children: [
                                if (_isWebpVideo)
                                  StickerView(path: _source.path, playback: _playback)
                                else if (widget.mediaType == StickerMediaType.picture)
                                  Image.file(_source)
                                else if (_controller != null && _controller!.value.isInitialized)
                                  Center(
                                    child: AspectRatio(
                                      aspectRatio: _controller!.value.aspectRatio,
                                      child: VideoPlayer(_controller!),
                                    ),
                                  )
                                else
                                  const SizedBox.expand(),
                                // The layers are captured from here on export, without the background.
                                Positioned.fill(
                                  child: RepaintBoundary(
                                    key: _layersKey,
                                    child: Stack(
                                      children: _layers.map((e) => Positioned.fill(child: e)).toList(),
                                    ),
                                  ),
                                ),
                              ]),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            });

            // Outside of the canvas, which is what the color picker sees.
            final preview = Stack(
              children: [
                imageDisplay,
                Positioned.fill(
                  child: ClipRRect(borderRadius: BorderRadius.circular(24), child: StickerCountdown(_playback)),
                ),
              ],
            );

            // Hidden while drawing, so that everything fits on the screen, which would scroll otherwise.
            final soundPanel = AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: _curve,
              alignment: Alignment.topCenter,
              child: !_isInPack || _drawing
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: EdgeInsets.only(top: isHorizontal ? 0 : 12, bottom: isHorizontal ? 12 : 0),
                      child: SoundPanel(
                        key: _soundPanelKey,
                        playback: _playback,
                        sound: _sound,
                        onChanged: _setSound,
                        isEnabled: !_exporting,
                      ),
                    ),
            );

            final undoButtons = AnimatedCrossFade(
              sizeCurve: _curve,
              firstCurve: _curve,
              secondCurve: _curve,
              firstChild: Container(),
              secondChild: Padding(
                padding: isHorizontal ? EdgeInsets.zero : EdgeInsets.only(top: 12),
                child: Row(children: [
                  IconButton.filledTonal(
                    tooltip: AppLocalizations.of(context)!.undo,
                    onPressed: !_hasDrawings && _clearedLayers == null ? null : _undoDrawing,
                    icon: Icon(Icons.undo),
                  ),
                  SizedBox(
                    width: 8,
                  ),
                  IconButton.filledTonal(
                    tooltip: AppLocalizations.of(context)!.redo,
                    onPressed: _undo.isEmpty
                        ? null
                        : () {
                            setState(() {
                              switch (_undo.removeLast()) {
                                case StrokeUndoEntry(:final stroke, :final painter):
                                  painter.strokes.add(stroke);
                                  painter.repaint();
                                case ClearUndoEntry():
                                  _removeDrawings();
                              }
                            });
                          },
                    icon: Icon(Icons.redo),
                  ),
                  SizedBox(
                    width: 8,
                  ),
                  Expanded(
                    child: Tooltip(
                      message: AppLocalizations.of(context)!.clearDrawings,
                      child: FilledButton.tonalIcon(
                        onPressed: _hasDrawings ? _clearDrawings : null,
                        label: Text(AppLocalizations.of(context)!.clear),
                        icon: Icon(Icons.delete),
                      ),
                    ),
                  ),
                ]),
              ),
              crossFadeState: _drawing ? CrossFadeState.showSecond : CrossFadeState.showFirst,
              duration: Duration(milliseconds: 200),
            );

            var doneButton = Row(
              children: [
                if (_editsExistingSticker)
                  FilledButton.tonal(
                    onPressed: _isBusy
                        ? null
                        : () async {
                            await addSticker(context, replace: true);
                          },
                    child: Text(AppLocalizations.of(context)!.replace),
                  ),
                if (_editsExistingSticker)
                  SizedBox(
                    width: 16,
                  ),
                Expanded(
                  child: FilledButton.icon(
                    icon: Icon(Icons.done),
                    onPressed: _isBusy
                        ? null
                        : () async {
                            await addSticker(context);
                          },
                    label: Text(AppLocalizations.of(context)!.addToPack),
                  ),
                ),
              ],
            );
            if (isHorizontal) {
              final double halfWidth = min(constraints.maxHeight - 16, min(500, constraints.maxWidth / 2 - 16));
              return Padding(
                padding: const EdgeInsets.all(8.0),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: 1024),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: halfWidth),
                          child: preview,
                        ),
                        SizedBox(
                          width: 12,
                        ),
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: halfWidth),
                          child: AspectRatio(
                            aspectRatio: 1,
                            child: SingleChildScrollView(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  editButtons,
                                  colorButtons,
                                  undoButtons,
                                  if (_drawing) SizedBox(height: 12),
                                  soundPanel,
                                  doneButton,
                                ],
                              ),
                            ),
                          ),
                        )
                      ],
                    ),
                  ),
                ),
              );
            }
            return Padding(
              padding: const EdgeInsets.all(12.0),
              child: Center(
                child: SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: 512),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        editButtons,
                        colorButtons,
                        preview,
                        undoButtons,
                        soundPanel,
                        SizedBox(height: 12),
                        doneButton,
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
      ),
      if (_message != null) ...[
        Positioned.fill(
          child: ModalBarrier(
            dismissible: false,
            color: Theme.of(context).colorScheme.surface.withAlpha(200),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            // Outside the Scaffold, so it needs its own Material for text styling
            child: Material(
              type: MaterialType.transparency,
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Text(
                      AppLocalizations.of(context)!.exporting,
                      style: Theme.of(context).textTheme.displaySmall,
                    ),
                    const SizedBox(
                      height: 12,
                    ),
                    SizedBox(
                      height: 64,
                      width: 64,
                      child: CircularProgressIndicator(
                        year2023: false,
                        value: _exportProgress,
                      ),
                    ),
                    const SizedBox(
                      height: 12,
                    ),
                    Text(
                      _message ?? "",
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    ],
  ),
);
  }

  void _addText() {
    _drawing = false;
    EditorText text = EditorText(
      outlineWidth: 10,
      outlineColor: Colors.transparent,
      text: "",
      transform: Matrix4.identity(),
      fontSize: 40,
      textColor: Colors.white,
    );
    _layers.add(_createTextLayer(text));

    setState(() {});
  }

  Future<void> addSticker(BuildContext context, {bool replace = false}) async {
    _playback.stop();
    setState(() {
      _exporting = true;
    });
    // It must have some, so it keeps the previous or default ones.
    final emojis = _emojis.text.isEmpty ? null : _emojis.text.characters.toList();
    try {
      if (replace && jsonEncode(_normalizedLayers) == _initialLayers) {
        // Encoding the same image again would take time and make it worse.
        final sticker = widget.pack.stickers[widget.index];
        if (emojis != null) sticker.emojis = emojis;
        if (_sound != sticker.sound) {
          await setStickerSound(widget.pack, sticker, _sound);
        } else {
          await widget.pack.onEdit();
        }
        if (!context.mounted) return;
        Navigator.of(context).pop();
        Navigator.of(context).pop();
        return;
      }
      // Make sure the canvas shows the current state before capturing it.
      await WidgetsBinding.instance.endOfFrame;
      final layers = _layersKey.currentContext!.findRenderObject() as RenderRepaintBoundary;

      final Uint8List data;
      if (widget.mediaType == StickerMediaType.picture) {
        final image = await renderSticker(layers, background: _source);
        try {
          data = await encodeStaticSticker(image);
        } finally {
          image.dispose();
        }
      } else {
        if (!context.mounted) return;
        data = await exportAnimatedSticker(layers, context);
      }
      final editorData = EditorData(
        background: _source.path,
        layers: _normalizedLayers,
      );
      if (widget.returnResult) {
        if (!context.mounted) return;
        Navigator.of(context).pop(data);
        return;
      }
      if (widget.index == trayIndex) {
        await widget.pack.setTrayData(data);
      } else {
        await addToPack(
          widget.pack,
          data,
          editorData: editorData,
          replace: replace ? widget.index : null,
          sound: _sound,
          emojis: emojis,
        );
      }
      if (!context.mounted) return;
      Navigator.of(context).pop();
      Navigator.of(context).pop();
    } on Exception catch (e) {
      if (mounted) {
        showDialog(
            context: context,
            builder: (context) {
              return ErrorDialog(
                title: AppLocalizations.of(context)!.couldntExportSticker,
                message: AppLocalizations.of(context)!.errorMessage + e.toString(),
              );
            });
      }
    } finally {
      if (mounted) {
        setState(() {
          _exporting = false;
          _message = null;
          _exportProgress = null;
        });
      }
    }
    return;
  }

  /// The layers in the coordinates they are saved in.
  List<EditorLayer> get _normalizedLayers => [
    for (final layer in _layers)
      layer is TextLayer ? TextLayer(_normalized(layer.text), rbKey: _rbKey) : layer,
  ];

  void _scaleTexts(double ratio) {
    for (EditorText text in _texts) {
      final transform = text.transform.storage;
      transform[12] *= ratio;
      transform[13] *= ratio;
      text.fontSize *= ratio;
      text.outlineWidth *= ratio;
    }
  }

  /// A copy of [text] in the 512x512 sticker coordinates editor data is saved in. Reverses [denormalizeTexts].
  EditorText _normalized(EditorText text) {
    final transform = text.transform.clone();
    transform.storage[12] /= scaleFactor;
    transform.storage[13] /= scaleFactor;
    return EditorText(
      text: text.text,
      transform: transform,
      fontSize: text.fontSize / scaleFactor * (FontsRegistry.sizeMultiplier(text.fontName) ?? 1),
      textColor: text.textColor,
      fontName: text.fontName,
      outlineColor: text.outlineColor,
      outlineWidth: text.outlineWidth / scaleFactor,
      background: text.background,
    );
  }

  void denormalizeTexts() {
    for (EditorText text in _texts) {
      final transform = text.transform.storage;
      transform[12] = transform[12] * scaleFactor;
      transform[13] = transform[13] * scaleFactor;
      text.fontSize *= scaleFactor;
      text.outlineWidth *= scaleFactor;
      text.fontSize /= FontsRegistry.sizeMultiplier(text.fontName) ?? 1;
    }
  }

  Future<Uint8List> exportAnimatedSticker(RenderRepaintBoundary layers, BuildContext context) async {
    if (_isWebpVideo && _layers.isEmpty) {
      final data = await _source.readAsBytes();
      // Encoded again if WhatsApp wouldn't accept it, which fixes most issues
      if ((await validateSticker(data, animated: true)).isEmpty) return data;
      if (!context.mounted) throw Exception();
    }
    final overlay = await renderSticker(layers);
    final Uint8List overlayBytes;
    try {
      overlayBytes = await encodeWebp(overlay, const WebPConfig(lossless: true));
    } finally {
      overlay.dispose();
    }
    final out = File("$mediaCacheDir/overlay_${uid()}.webp");
    try {
      await out.writeAsBytes(overlayBytes);
      if (!context.mounted) throw Exception();
      return await _encodeAnimatedSticker(out, context);
    } finally {
      try {
        await out.delete();
      } catch (_) {}
    }
  }

  /// Draws the layers rendered into [out] over the background.
  Future<Uint8List> _encodeAnimatedSticker(File out, BuildContext context) async {
    if (_isWebpVideo) {
      if (context.mounted) {
        _message = AppLocalizations.of(context)!.firstAttempt;
        setState(() {});
      }
      final result = await GifTranscoder.transcodeWebpWithOverlay(
        webpPath: _source.path,
        overlayBytes: await out.readAsBytes(),
        onProgress: (attempt, attempts, progress) {
          if (!mounted) return;
          final l10n = AppLocalizations.of(context)!;
          setState(() {
            _message = attempt == 0
                ? l10n.firstAttempt
                : attempt == attempts - 1
                    ? l10n.thirdAttempt
                    : l10n.secondAttempt;
            _exportProgress = progress;
          });
        },
      );
      if (result.lengthInBytes / 1024 > 500) {
        if (!context.mounted) throw Exception();
        showDialog(
          context: context,
          builder: (context) {
            return ErrorDialog(
              title: AppLocalizations.of(context)!.exportWebpFailed,
              message: AppLocalizations.of(context)!.stickerTooLargeMsg,
            );
          },
        );
        throw Exception("WebP file too big");
      }
      return result;
    }
    final service = OverlayAndEncodeService();
    final output = File("$mediaCacheDir/exported_${uid()}.webp");
    Stopwatch sw = Stopwatch()..start();
    Uint8List? data;
    double quality = 60;
    int fps = 24;

    for (int attempt = 0; attempt < 3; attempt++) {
      if (context.mounted) {
        switch (attempt) {
          case 0:
            _message = AppLocalizations.of(context)!.firstAttempt;
          case 1:
            _message = AppLocalizations.of(context)!.secondAttempt;
          case 2:
            _message = AppLocalizations.of(context)!.thirdAttempt;
        }
      }
      setState(() {});
      var config = WebPConfig(
        lossless: false,
        quality: quality,
        alphaCompression: 1,
        method: 4,
      );
      await service.start(
          videoFile: _source.path, overlayFile: out.path, outputFile: output.path, config: config, fps: fps);
      await for (final update in service.progressStream) {
        if (update.status == Status.SUCCESS) {
          break;
        } else if (update.status == Status.RUNNING) {
          _exportProgress = update.progress;
          setState(() {});
        } else if (update.status == Status.FAILED) {
          if (context.mounted) {
            showDialog(
              context: context,
              builder: (context) {
                return ErrorDialog(
                  title: AppLocalizations.of(context)!.exportWebpFailed,
                  message: AppLocalizations.of(context)!.exportWebpFailedMsg,
                );
              },
            );
          }
        }
      }
      print("Exported WebP in ${sw.elapsedMilliseconds}ms");
      data = await output.readAsBytes();
      print("Output size: ${data.lengthInBytes / 1024}kiB");
      if (data.lengthInBytes / 1024 < 500) {
        break;
      } else {
        print("Result is ${data.lengthInBytes / 500 / 1024} times too big");
        if (data.lengthInBytes / 1024 > 550) {
          // If the sticker is really too large, the only solution is to drop frames
          fps = (fps / (data.lengthInBytes / 1024) * 550).round();
        }
        quality -= 20;
        print("New configuration: q=$quality fps=$fps");
      }
    }
    try {
      await output.delete();
    } catch (_) {}
    data = ensureAnimated(data!);
    if (data.lengthInBytes / 1024 > 500) {
      if (!context.mounted) throw Exception();
      Navigator.of(context).pop();
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(AppLocalizations.of(context)!.stickerTooLarge),
          content: Text(AppLocalizations.of(context)!.stickerTooLargeMsg),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
              },
              child: Text(
                AppLocalizations.of(context)!.ok,
              ),
            )
          ],
        ),
      );
      throw Exception("Sticker too large");
    }
    return data;
  }

  void onMatrixUpdate(Matrix4 translationDeltaMatrix, Matrix4 scaleDeltaMatrix, Matrix4 rotationDeltaMatrix) {
    if (_drawing) {
      _brushPos = Offset(_brushPos.dx + translationDeltaMatrix.row0.w, _brushPos.dy + translationDeltaMatrix.row1.w);
      final painter = (_layers.last as DrawLayer).painter;
      painter.strokes.last.points.add(_brushPos / scaleFactor);
      painter.repaint();
      setState(() {});
      return;
    }

    if (_currentTextLayer == null) return;
    // If we just use matrix here it breaks when switching between layers
    var newTransform = _currentTextLayer!.text.transform;
    newTransform = translationDeltaMatrix * newTransform;
    newTransform = scaleDeltaMatrix * newTransform;
    newTransform = rotationDeltaMatrix * newTransform;
    _currentTextLayer!.update(newTransform);
    return;
  }

  void onGestureStart(Offset focalPoint) {
    if (_drawing) {
      _undo.clear();
      _brushPos = focalPoint;
      if (_layers.lastOrNull is! DrawLayer) {
        _layers.add(DrawLayer()..painter.scaleFactor = scaleFactor);
      }
      final painter = (_layers.last as DrawLayer).painter;

      painter.strokes.add(Stroke(_brushColor, _brushSize));
      painter.repaint();
      setState(() {});
      return;
    }
    double minDistance = double.infinity;
    for (final TextLayer layer in _layers.whereType<TextLayer>()) {
      Vector4 center = Vector4(scaleFactor * 256, scaleFactor * 256, 1, 1);
      center.applyMatrix4(layer.text.transform);
      Offset position = Offset(center.x, center.y);
      Offset delta = position - focalPoint;
      if (minDistance > delta.distanceSquared) {
        minDistance = delta.distanceSquared;
        _currentTextLayer = layer;
      }
    }
    return;
  }

  void _setColor(Color c) async {
    if (c == Colors.transparent) {
      _pickedColor = await showDialog(
          context: context,
          builder: (context) => EyedropperDialog(_rbKey.currentContext!.findRenderObject() as RenderRepaintBoundary));
      c = _pickedColor!;
    }
    setState(() {
      _brushColor = c;
    });
  }

  bool get _hasDrawings =>
      _layers.whereType<DrawLayer>().any((layer) => layer.painter.strokes.isNotEmpty);

  void _clearDrawings() {
    _removeDrawings();
    _undo.clear();
    setState(() {});
  }

  /// Removes the draw layers that have strokes, keeping them in [_clearedLayers].
  void _removeDrawings() {
    _clearedLayers = [
      for (final (i, layer) in _layers.indexed)
        if (layer is DrawLayer && layer.painter.strokes.isNotEmpty) (i, layer),
    ];
    _layers.removeWhere((layer) => layer is DrawLayer && layer.painter.strokes.isNotEmpty);
  }

  void _undoDrawing() {
    // Strokes drawn after a clear are undone first, then the clear itself.
    if (_hasDrawings) {
      final layer = _layers.whereType<DrawLayer>().lastWhere((layer) => layer.painter.strokes.isNotEmpty);
      _undo.add(StrokeUndoEntry(layer.painter.strokes.removeLast(), layer.painter));
      layer.painter.repaint();
    } else {
      for (final (i, layer) in _clearedLayers!) {
        _layers.insert(min(i, _layers.length), layer);
      }
      _clearedLayers = null;
      _undo.add(ClearUndoEntry());
    }
    setState(() {});
  }

  Map<String, dynamic> toJson() {
    return {
      "layers": _layers.map((layer) => layer.toJson()).toList(),
    };
  }

  void _dumpLayers() {
    print("Layers:");
    for (final layer in _layers) {
      log(layer.toJson().toString());
    }
  }
}

/// An undone drawing action that can be redone.
sealed class UndoEntry {}

class StrokeUndoEntry extends UndoEntry {
  final Stroke stroke;
  final DrawingPainter painter;

  StrokeUndoEntry(this.stroke, this.painter);
}

class ClearUndoEntry extends UndoEntry {}

abstract class EditorLayer extends Widget {
  const EditorLayer({super.key});

  Map<String, dynamic> toJson();

  static EditorLayer fromJson(Map<String, dynamic> json, GlobalKey rbKey) {
    switch (json["type"]) {
      case "draw":
        return DrawLayer.fromJson(json);
      case "text":
        return TextLayer.fromJson(json, rbKey);
      case "image":
        throw Exception("Not supported yet");
      default:
        throw Exception("Unsupported layer type");
    }
  }
}
