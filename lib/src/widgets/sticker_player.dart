import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:stickers/src/data/sticker_previews.dart';
import 'package:stickers/src/native_library.dart';

/// Plays an animated sticker. Notifies its listeners when there is a new frame.
///
/// Each player has a few frames ready, so that nothing else the app does, such
/// as loading other stickers, makes it stutter. They are decoded by
/// sticker_player.cpp, as Flutter would decode and upload the frames of all
/// stickers one after the other, which is too slow to play a page of them.
class StickerPlayer extends ChangeNotifier {
  StickerPlayer(String path) : _source = _Source(path) {
    _Scheduler.players.add(this);
  }

  _Source _source;
  bool _isPlaying = false;

  _Frame? _current;

  /// The decoded frames after the current one.
  final _next = Queue<_Frame>();

  /// When the next frame must be shown, by the clock of [_Scheduler]. Null until it's ready.
  int? _due;

  /// The first frame is loaded even when this is set to false.
  set isPlaying(bool value) {
    if (_isPlaying != value) _due = null;
    _isPlaying = value;
    _Scheduler.update();
  }

  /// Plays another file, the last frame stays until it's loaded.
  void open(String path) {
    _source.release();
    _source = _Source(path);
    _clearNext();
    _Scheduler.update();
  }

  int get _framesAhead => _source.requested - _source.loaded + _next.length;

  bool get _needsFrame =>
      !_source.isDecoding &&
      !_source.hasFailed &&
      (_isPlaying ? _framesAhead < _Scheduler._framesAhead : _source.requested == 0);

  /// Lower is more urgent.
  int get _urgency {
    if (!_isPlaying) return _Scheduler._framesAhead;
    return _source.requested == 0 ? -1 : _framesAhead;
  }

  void _add(_Frame frame) {
    _next.add(frame);
    // The first frame is shown right away.
    if (_source.loaded++ == 0) _showNext();
  }

  void _showNext() {
    _current?.image.dispose();
    _current = _next.removeFirst();
    notifyListeners();
  }

  void _clearNext() {
    for (final frame in _next) {
      frame.image.dispose();
    }
    _next.clear();
    _due = null;
  }

  /// Paints the current frame in the center of [size], if there is one yet.
  void paint(ui.Canvas canvas, ui.Size size) {
    final frame = _current;
    if (frame == null) return;
    final target = ui.Rect.fromCircle(center: size.center(ui.Offset.zero), radius: size.shortestSide / 2);
    canvas.drawImageRect(frame.image, frame.source, target, ui.Paint()..filterQuality = ui.FilterQuality.low);
  }

  @override
  void dispose() {
    _Scheduler.players.remove(this);
    _source.release();
    _clearNext();
    _current?.image.dispose();
    super.dispose();
  }
}

/// A frame, which is the part [source] of [image], and its duration in milliseconds.
typedef _Frame = ({ui.Image image, ui.Rect source, int duration});

/// A file being decoded.
class _Source {
  _Source(String path)
    : native = using((arena) {
        final bytes = path.toNativeUtf8(allocator: arena);
        return _newPlayer(bytes, bytes.length);
      });

  final Pointer<Void> native;
  bool isDecoding = false;
  bool isReleased = false;
  bool hasFailed = false;

  /// Number of frames that were requested, and that are ready.
  int requested = 0, loaded = 0;

  void release() {
    isReleased = true;
    if (!isDecoding) _deletePlayer(native);
  }
}

/// Decodes the frames of all [players] ahead of time, and shows them when they are due.
abstract final class _Scheduler {
  /// Number of frames each player has ready. Enough to get past the time it takes to load other stickers.
  static const _framesAhead = 3;

  /// Frames per image. Uploading an image has a cost, but so does copying the pixels, which is done on the UI thread.
  static const _framesPerJob = 4;

  /// Enough to keep all decoding threads busy. More urgent frames have to wait for the jobs already started.
  static const _maxJobs = 3;

  static final players = <StickerPlayer>{};

  static final _clock = Stopwatch()..start();
  static bool _isUpdating = false;
  static Timer? _timer;
  static bool _isDrawing = false;

  /// The frames being decoded, by the address of the native job.
  static final _jobs = <int, List<(StickerPlayer, _Source)>>{};

  /// Completes when the frames of the last decoded job are ready.
  static Future<void> _lastUpload = Future.value();

  static final _port = ReceivePort()..listen((address) => _onDecoded(Pointer.fromAddress(address as int)));

  /// Continues decoding and playing, once everything that changes at the same time has.
  static void update() {
    if (_isUpdating) return;
    _isUpdating = true;
    scheduleMicrotask(() {
      _isUpdating = false;
      _decode();
      _scheduleShow();
    });
  }

  static void _decode() {
    final size = StickerPreviews.size;
    while (_jobs.length < _maxJobs) {
      final waiting = [
        for (final player in players)
          if (player._needsFrame) player,
      ]..sort((a, b) => a._urgency - b._urgency);
      if (waiting.isEmpty) return;

      final frames = [for (final player in waiting.take(_framesPerJob)) (player, player._source)];
      using((arena) {
        final native = arena<Pointer<Void>>(frames.length);
        for (final (i, (_, source)) in frames.indexed) {
          native[i] = source.native;
          source.isDecoding = true;
          source.requested++;
        }
        final job = _startJob(native, frames.length, size, _port.sendPort.nativePort, NativeApi.postCObject.cast());
        _jobs[job.address] = frames;
      });
    }
  }

  static Future<void> _onDecoded(Pointer<_Job> job) async {
    final frames = _jobs.remove(job.address)!;
    for (final (i, (_, source)) in frames.indexed) {
      source.isDecoding = false;
      source.hasFailed = job.ref.durations[i] == 0;
      if (source.isReleased) _deletePlayer(source.native);
    }
    _decode();

    final previous = _lastUpload;
    final upload = Completer<void>();
    _lastUpload = upload.future;
    try {
      final size = StickerPreviews.size;
      final image = await _upload(job.ref.pixels, frames.length * size, size);
      await previous;
      for (final (i, (player, source)) in frames.indexed) {
        if (source.isReleased || source.hasFailed) continue;
        final rect = ui.Offset((i * size).toDouble(), 0) & ui.Size.square(size.toDouble());
        // Without the outer half pixels, which are blended with the next sticker when scaled.
        player._add((image: image.clone(), source: rect.deflate(.5), duration: job.ref.durations[i]));
      }
      image.dispose();
    } finally {
      _deleteJob(job);
      upload.complete();
    }
    update();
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

  static Iterable<StickerPlayer> get _ready => players.where((player) => player._isPlaying && player._next.isNotEmpty);

  static void _scheduleShow() {
    _timer?.cancel();
    if (_isDrawing || _ready.isEmpty) return;
    final now = _clock.elapsedMilliseconds;
    final due = [for (final player in _ready) ?player._due];
    var next = due.isEmpty ? now : due.reduce(min);
    // Stickers starting to play join the others, so that those of the same speed change at the same time.
    if (due.length < _ready.length) next = min(next, now + 50);
    for (final player in _ready) {
      player._due ??= next;
    }
    _timer = Timer(Duration(milliseconds: max(next - now, 0)), _show);
  }

  static void _show() {
    final now = _clock.elapsedMilliseconds;
    for (final player in _ready.toList()) {
      // Frames due soon are shown now, to draw less often.
      if (player._due! > now + 8) continue;
      player._showNext();
      final duration = player._current!.duration;
      player._due = player._due! + duration;
      // Too late to catch up.
      if (player._due! <= now) player._due = now + duration;
    }
    _decode();
    // So nothing is played while the app is in the background.
    _isDrawing = true;
    SchedulerBinding.instance.endOfFrame.then((_) {
      _isDrawing = false;
      update();
    });
  }
}

/// The result of decoding, see sticker_player.cpp.
final class _Job extends Struct {
  external Pointer<Uint8> pixels;

  @Array(_Scheduler._framesPerJob)
  external Array<Int32> durations;
}

typedef _PostCObject = Pointer<Void>;

final _newPlayer = nativeLibrary
    .lookupFunction<Pointer<Void> Function(Pointer<Utf8>, Int32), Pointer<Void> Function(Pointer<Utf8>, int)>(
      'sticker_player_new',
    );
final _deletePlayer = nativeLibrary.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
  'sticker_player_delete',
);
final _startJob = nativeLibrary
    .lookupFunction<
      Pointer<_Job> Function(Pointer<Pointer<Void>>, Int32 count, Int32 size, Int64 port, _PostCObject),
      Pointer<_Job> Function(Pointer<Pointer<Void>>, int count, int size, int port, _PostCObject)
    >('sticker_players_decode');
final _deleteJob = nativeLibrary.lookupFunction<Void Function(Pointer<_Job>), void Function(Pointer<_Job>)>(
  'sticker_job_delete',
);
