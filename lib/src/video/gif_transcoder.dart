import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Rect, Size;

import 'package:ffi/ffi.dart';
import 'package:stickers/src/native_library.dart';
import 'package:whatsapp_stickers_plus/whatsapp_stickers.dart';

/// WhatsApp rejects animated stickers above this size.
const int maxStickerBytes = WhatsappStickerLimits.maxAnimatedStickerKb * 1024;

class GifInfo {
  final Size size;

  /// How long each frame is shown.
  final List<Duration> frameDurations;

  GifInfo({required this.size, required this.frameDurations});

  late final Duration duration = frameDurations.fold(Duration.zero, (sum, duration) => sum + duration);
}

/// Creates animated stickers from GIFs and other stickers. The work is done by sticker_transcoder.cpp.
class GifTranscoder {
  /// Checks if a file is a valid GIF by checking extension and GIF magic bytes ('GIF87a' or 'GIF89a').
  static bool isGifFile(String filePath) {
    try {
      final parts = filePath.toLowerCase().split('.');
      if (parts.length < 2 || parts.last != 'gif') return false;
      final file = File(filePath);
      if (!file.existsSync() || file.lengthSync() < 6) return false;
      final raf = file.openSync();
      final header = raf.readSync(6);
      raf.closeSync();
      final headerStr = String.fromCharCodes(header);
      return headerStr == 'GIF87a' || headerStr == 'GIF89a';
    } catch (_) {
      return false;
    }
  }

  /// Returns null if the GIF at [path] can't be read.
  static Future<GifInfo?> inspect(String path) => Isolate.run(() {
    return using((arena) {
      final result = _gifInfo(path.toNativeUtf8(allocator: arena));
      if (result == nullptr) return null;
      try {
        return GifInfo(
          size: Size(result[0].toDouble(), result[1].toDouble()),
          frameDurations: [for (var i = 0; i < result[2]; i++) Duration(milliseconds: result[3 + i])],
        );
      } finally {
        _free(result.cast());
      }
    });
  });

  /// Creates a sticker from the part of the GIF at [path] between [start] and [end].
  ///
  /// It's meant to be edited, so it has a high quality instead of respecting WhatsApp's size limit, which
  /// [fitSticker] does afterwards.
  ///
  /// [crop] is a fraction of the GIF after it's rotated clockwise by [rotationDegrees]. The sticker is transparent
  /// where it isn't covered, unless [stretch] is set.
  static Future<Uint8List> createSticker(
    String path, {
    Rect crop = const Rect.fromLTRB(0, 0, 1, 1),
    int rotationDegrees = 0,
    bool stretch = false,
    double speed = 1,
    Duration start = Duration.zero,
    required Duration end,
    void Function(double progress)? onProgress,
  }) {
    return _run(onProgress, (arena, state, size) {
      final edges = arena<Double>(4);
      edges.asTypedList(4).setAll(0, [crop.left, crop.top, crop.right, crop.bottom]);
      return _gifToWebp(
        path.toNativeUtf8(allocator: arena),
        edges,
        rotationDegrees,
        stretch ? 1 : 0,
        speed,
        start.inMicroseconds / 1000,
        end.inMicroseconds / 1000,
        state,
        size,
      );
    });
  }

  /// Encodes the sticker [webp] again, with the best quality and frame rate with which it's accepted by WhatsApp.
  ///
  /// [overlay] is drawn over it. These are the premultiplied RGBA pixels of an image of 512x512.
  static Future<Uint8List> fitSticker(
    Uint8List webp, {
    Uint8List? overlay,
    void Function(double progress)? onProgress,
  }) {
    if (overlay != null && overlay.length != 512 * 512 * 4) {
      throw ArgumentError.value(overlay.length, "overlay", "Unexpected size");
    }
    return _run(
      onProgress,
      (arena, state, size) => _addOverlay(
        _copy(webp, arena),
        webp.length,
        overlay == null ? nullptr : _copy(overlay, arena),
        maxStickerBytes,
        state,
        size,
      ),
    );
  }

  /// Returns the premultiplied RGBA pixels of [count] evenly spaced frames, whose shorter side is [shortSide] pixels
  /// at most, with their width and height.
  static Future<(int, int, List<Uint8List>)> thumbnails(String path, int count, int shortSide) => Isolate.run(() {
    return using((arena) {
      final size = arena<Int32>(2);
      final result = _gifThumbnails(path.toNativeUtf8(allocator: arena), count, shortSide, size);
      if (result == nullptr) return (0, 0, const <Uint8List>[]);
      try {
        final length = size[0] * size[1] * 4;
        return (
          size[0],
          size[1],
          [for (var i = 0; i < count; i++) Uint8List.fromList((result + i * length).asTypedList(length))],
        );
      } finally {
        _free(result.cast());
      }
    });
  });

  static Pointer<Uint8> _copy(Uint8List bytes, Allocator allocator) {
    final pointer = allocator<Uint8>(max(bytes.length, 1));
    pointer.asTypedList(bytes.length).setAll(0, bytes);
    return pointer;
  }

  /// Calls [work] in another isolate. It's given a TaskState, and where to write the size of its result.
  static Future<Uint8List> _run(
    void Function(double progress)? onProgress,
    Pointer<Uint8> Function(Arena arena, Pointer<Int32> state, Pointer<Int32> size) work,
  ) async {
    final state = calloc<Int32>(2);
    final timer = Timer.periodic(const Duration(milliseconds: 50), (_) => onProgress?.call(state[0] / 1000));
    try {
      return await _runIsolated(state.address, work);
    } finally {
      timer.cancel();
      calloc.free(state);
    }
  }

  /// Separate, so that only what is needed is sent to the isolate.
  static Future<Uint8List> _runIsolated(
    int state,
    Pointer<Uint8> Function(Arena arena, Pointer<Int32> state, Pointer<Int32> size) work,
  ) {
    return Isolate.run(() {
      return using((arena) {
        final size = arena<Int32>();
        final result = work(arena, Pointer.fromAddress(state), size);
        if (result == nullptr) throw const FormatException("The animation can't be read");
        try {
          return Uint8List.fromList(result.asTypedList(size.value));
        } finally {
          _free(result.cast());
        }
      });
    });
  }
}

final _free = nativeLibrary.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('sticker_free');

final _gifInfo = nativeLibrary
    .lookupFunction<Pointer<Int32> Function(Pointer<Utf8>), Pointer<Int32> Function(Pointer<Utf8>)>('gif_info');

final _gifThumbnails = nativeLibrary
    .lookupFunction<
      Pointer<Uint8> Function(Pointer<Utf8>, Int32, Int32, Pointer<Int32>),
      Pointer<Uint8> Function(Pointer<Utf8>, int, int, Pointer<Int32>)
    >('gif_thumbnails');

final _gifToWebp = nativeLibrary
    .lookupFunction<
      Pointer<Uint8> Function(
        Pointer<Utf8>,
        Pointer<Double>,
        Int32,
        Int32,
        Double,
        Double,
        Double,
        Pointer<Int32>,
        Pointer<Int32>,
      ),
      Pointer<Uint8> Function(
        Pointer<Utf8>,
        Pointer<Double>,
        int,
        int,
        double,
        double,
        double,
        Pointer<Int32>,
        Pointer<Int32>,
      )
    >('gif_to_webp');

final _addOverlay = nativeLibrary
    .lookupFunction<
      Pointer<Uint8> Function(Pointer<Uint8>, Int32, Pointer<Uint8>, Int32, Pointer<Int32>, Pointer<Int32>),
      Pointer<Uint8> Function(Pointer<Uint8>, int, Pointer<Uint8>, int, Pointer<Int32>, Pointer<Int32>)
    >('sticker_add_overlay');
