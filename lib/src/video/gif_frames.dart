import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// The frames of a GIF, which are decoded each time they are iterated.
///
/// Most GIFs only store what changes from one frame to the next. The decoder of the image package converts the previous
/// frame to the colors of the next one to combine them, which makes some dark pixels transparent, so it's done here.
class GifFrames extends Iterable<img.Image> {
  GifFrames._(this._bytes, this._info);

  /// Returns null if [bytes] aren't a GIF with at least one frame.
  static GifFrames? parse(Uint8List bytes) {
    final info = img.GifDecoder().startDecode(bytes);
    return info is img.GifInfo && info.frames.isNotEmpty ? GifFrames._(bytes, info) : null;
  }

  final Uint8List _bytes;
  final img.GifInfo _info;

  int get width => _info.width;

  int get height => _info.height;

  @override
  int get length => _info.frames.length;

  /// The duration of each frame in milliseconds.
  late final List<int> durations = [
    for (final frame in _info.frames) frame.duration > 0 ? frame.duration * 10 : 100,
  ];

  late final int totalDuration = durations.reduce((a, b) => a + b);

  @override
  Iterator<img.Image> get iterator => _decode().iterator;

  Iterable<img.Image> _decode() sync* {
    final decoder = img.GifDecoder();
    final info = decoder.startDecode(_bytes) as img.GifInfo;
    final canvas = img.Image(width: width, height: height, numChannels: 4);
    for (final (i, part) in info.frames.indexed) {
      final pixels = decoder.decodeFrame(i);
      final previous = part.disposal == 3 ? canvas.clone() : null;
      if (pixels != null) {
        for (final pixel in pixels) {
          if (pixel.a != 0) canvas.setPixelRgba(pixel.x + part.x, pixel.y + part.y, pixel.r, pixel.g, pixel.b, 255);
        }
      }
      yield canvas.clone()..frameDuration = durations[i];

      if (previous != null) {
        img.compositeImage(canvas, previous, blend: img.BlendMode.direct);
      } else if (part.disposal == 2) {
        final right = part.x + part.width, bottom = part.y + part.height;
        for (final pixel in canvas) {
          if (pixel.x >= part.x && pixel.x < right && pixel.y >= part.y && pixel.y < bottom) {
            pixel.setRgba(0, 0, 0, 0);
          }
        }
      }
    }
  }
}
