import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:stickers/src/data/sticker_previews.dart';

/// Plays an animated sticker. Notifies its listeners when there is a new frame.
///
/// The frames of all players are decoded together into a single image, by
/// sticker_player.cpp. Flutter would decode and upload them one after the
/// other, which is too slow to play a page of stickers.
class StickerPlayer extends ChangeNotifier {
  StickerPlayer(String path) : _native = _create(path) {
    _players.add(this);
  }

  static final _players = <StickerPlayer>{};

  Pointer<Void> _native;
  bool _isPlaying = false;

  /// Whether the first frame of the current file was rendered.
  bool _isLoaded = false;

  ui.Image? _image;
  ui.Rect _source = ui.Rect.zero;

  /// The first frame is loaded even when this is set to false.
  set isPlaying(bool value) {
    _isPlaying = value;
    if (value || !_isLoaded) _Renderer.start();
  }

  /// Plays another file, the last frame stays until it's loaded.
  void open(String path) {
    _Renderer.release(_native);
    _native = _create(path);
    _isLoaded = false;
    _Renderer.start();
  }

  void _setFrame(ui.Image image, ui.Rect source) {
    _image?.dispose();
    _image = image;
    // Without the outer half pixels, which are blended with the next sticker when scaled.
    _source = source.deflate(.5);
    notifyListeners();
  }

  /// Paints the current frame in the center of [size], if there is one yet.
  void paint(ui.Canvas canvas, ui.Size size) {
    final image = _image;
    if (image == null) return;
    final target = ui.Rect.fromCircle(center: size.center(ui.Offset.zero), radius: size.shortestSide / 2);
    canvas.drawImageRect(image, _source, target, ui.Paint()..filterQuality = ui.FilterQuality.low);
  }

  @override
  void dispose() {
    _players.remove(this);
    _Renderer.release(_native);
    _image?.dispose();
    super.dispose();
  }

  static Pointer<Void> _create(String path) => using((arena) {
    final bytes = path.toNativeUtf8(allocator: arena);
    return _newPlayer(bytes, bytes.length);
  });
}

typedef _NewNative = Pointer<Void> Function(Pointer<Utf8>, Int32);
typedef _DeleteNative = Void Function(Pointer<Void>);
typedef _RenderNative =
    Pointer<Uint8> Function(
      Pointer<Pointer<Void>>,
      Int32 count,
      Int32 elapsed,
      Int32 size,
      Int32 columns,
      Pointer<Int32> next,
    );
typedef _Render =
    Pointer<Uint8> Function(Pointer<Pointer<Void>>, int count, int elapsed, int size, int columns, Pointer<Int32> next);

final _library = DynamicLibrary.open('libstickers.so');
final _newPlayer = _library.lookupFunction<_NewNative, Pointer<Void> Function(Pointer<Utf8>, int)>(
  'sticker_player_new',
);
final _deletePlayer = _library.lookupFunction<_DeleteNative, void Function(Pointer<Void>)>('sticker_player_delete');

typedef _Request = ({List<int> players, int elapsed, int size, int columns});

/// Address of the pixels, and milliseconds until a player needs its next frame.
typedef _Response = ({int pixels, int next});

/// Renders the frames of all [StickerPlayer]s, while there is something to play.
abstract final class _Renderer {
  /// Stickers per image. Their pixels are copied on the UI thread, so copying all at once could delay a frame.
  static const _columns = 4;

  static final _worker = _Worker();
  static bool _isRunning = false;
  static bool _isRendering = false;

  /// Replaced players, deleted once they aren't being rendered.
  static final _released = <Pointer<Void>>[];

  /// Number of rendered frames that aren't shown yet, except for the first ones.
  static int _waiting = 0;

  /// Completes when the last rendered pixels are uploaded.
  static Future<void> _uploaded = Future.value();

  /// Completes when the last rendered frames, except for the first ones, are shown.
  static Future<void> _shown = Future.value();

  /// Completed when there may be something to render.
  static Completer<void> _changed = Completer();

  static void start() {
    _notify();
    if (!_isRunning) _run();
  }

  static void _notify() {
    if (!_changed.isCompleted) _changed.complete();
  }

  static void release(Pointer<Void> player) {
    _released.add(player);
    if (!_isRendering) _deleteReleased();
  }

  static void _deleteReleased() {
    _released.forEach(_deletePlayer);
    _released.clear();
  }

  static Future<void> _run() async {
    _isRunning = true;
    try {
      final time = Stopwatch()..start();
      // When the last rendered frames are due, and how long they last.
      var position = 0, duration = 0;
      while (true) {
        // Lets all stickers that come into view at the same time start together.
        await null;
        _changed = Completer();

        // The first frames come first, starting with the stickers in view. The others are rendered ahead.
        final playing = StickerPlayer._players.where((player) => player._isPlaying);
        var players = playing.where((player) => !player._isLoaded).toList();
        if (players.isEmpty) players = StickerPlayer._players.where((p) => !p._isLoaded).take(_columns).toList();
        final isLoading = players.isNotEmpty;
        if (!isLoading) players = playing.toList();
        if (players.isEmpty) return;
        if (!isLoading && _waiting == 2) {
          await _changed.future;
          continue;
        }

        // Skips frames when late, but continues where it stopped after a pause.
        final due = max(position + duration, time.elapsedMilliseconds);
        final native = [for (final player in players) player._native];
        _isRendering = true;
        final response = await _worker.render((
          players: [for (final player in native) player.address],
          elapsed: min(due - position, 100),
          size: StickerPreviews.size,
          columns: _columns,
        ));
        _isRendering = false;
        _deleteReleased();

        // The pixels are overwritten by the second next call.
        await _uploaded;
        final rows = _uploadRows(response.pixels, players.length);
        _uploaded = rows;
        if (isLoading) {
          for (final (i, player) in players.indexed) {
            if (player._native == native[i]) player._isLoaded = true;
          }
          rows.then((rows) => _show(players, native, rows));
        } else {
          position = due;
          duration = response.next;
          _waiting++;
          _shown = _showAt(Duration(milliseconds: due) - time.elapsed, _shown, players, native, rows);
        }
      }
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack, context: ErrorDescription('playing stickers')),
      );
    } finally {
      _isRunning = false;
      _isRendering = false;
    }
  }

  static Future<void> _showAt(
    Duration delay,
    Future<void> previous,
    List<StickerPlayer> players,
    List<Pointer<Void>> native,
    Future<List<ui.Image>> rows,
  ) async {
    try {
      await Future.wait([previous, Future.delayed(delay)]);
      _show(players, native, await rows);
      // So nothing is played while the app is in the background.
      await SchedulerBinding.instance.endOfFrame;
    } finally {
      _waiting--;
      _notify();
    }
  }

  static void _show(List<StickerPlayer> players, List<Pointer<Void>> native, List<ui.Image> rows) {
    final size = StickerPreviews.size.toDouble();
    for (final (i, player) in players.indexed) {
      // Replaced or disposed meanwhile.
      if (player._native != native[i] || !StickerPlayer._players.contains(player)) continue;
      player._setFrame(rows[i ~/ _columns].clone(), ui.Offset(i % _columns * size, 0) & ui.Size.square(size));
    }
    for (final row in rows) {
      row.dispose();
    }
  }

  static Future<List<ui.Image>> _uploadRows(int pixels, int count) async {
    final size = StickerPreviews.size;
    const bytesPerPixel = 4;
    return [
      for (var i = 0; i < count; i += _columns)
        await _upload(Pointer.fromAddress(pixels + i * size * size * bytesPerPixel), _columns * size, size),
    ];
  }

  static Future<ui.Image> _upload(Pointer<Uint8> pixels, int width, int height) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(pixels.asTypedList(width * height * 4));
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: width,
      height: height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    final codec = await descriptor.instantiateCodec();
    final frame = await codec.getNextFrame();
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    return frame.image;
  }
}

/// Isolate that waits for the frames to be decoded.
class _Worker {
  _Worker() {
    _responses.listen((message) {
      if (message is SendPort) {
        _requests.complete(message);
      } else {
        _response!.complete(message as _Response);
      }
    });
    Isolate.spawn(_main, _responses.sendPort, debugName: 'stickers');
  }

  final _responses = ReceivePort();
  final _requests = Completer<SendPort>();
  Completer<_Response>? _response;

  Future<_Response> render(_Request request) async {
    final port = await _requests.future;
    final response = _response = Completer();
    port.send(request);
    return response.future;
  }

  static void _main(SendPort responses) {
    final render = DynamicLibrary.open(
      'libstickers.so',
    ).lookupFunction<_RenderNative, _Render>('sticker_players_render');
    final requests = ReceivePort();
    responses.send(requests.sendPort);
    requests.cast<_Request>().listen((request) {
      using((arena) {
        final count = request.players.length;
        final players = arena<Pointer<Void>>(count);
        for (var i = 0; i < count; i++) {
          players[i] = Pointer.fromAddress(request.players[i]);
        }
        final next = arena<Int32>();
        final pixels = render(players, count, request.elapsed, request.size, request.columns, next);
        responses.send((pixels: pixels.address, next: next.value));
      });
    });
  }
}
