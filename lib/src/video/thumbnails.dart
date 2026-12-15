import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:stickers/src/video/gif_transcoder.dart';

const _thumbnailsChannel = EventChannel('de.loicezt.stickers/thumbnails');

/// Streams [count] evenly spaced thumbnails of the video or GIF at [path], for display in a
/// timeline. Each is scaled down so its shorter side is [shortSide] pixels, enough to cover a
/// [shortSide]-pixel square cell in any orientation. Each event is the thumbnail's slot index
/// and image; video frames arrive one by one as they're decoded, and slots whose frame couldn't
/// be decoded are skipped. The listener owns the emitted images and must dispose them.
Stream<(int, ui.Image)> loadVideoThumbnails(
  String path, {
  required bool isGif,
  int count = 10,
  required int shortSide,
}) {
  if (isGif) return _loadGifThumbnails(path, count, shortSide);

  final encoded = _thumbnailsChannel
      .receiveBroadcastStream({'path': path, 'count': count, 'shortSide': shortSide})
      .map((event) {
        final map = event as Map;
        return (map['index'] as int, map['bytes'] as Uint8List);
      });

  return encoded.asyncExpand((entry) async* {
    final (index, bytes) = entry;
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      yield (index, frame.image);
    } catch (e) {
      debugPrint("Failed to decode thumbnail: $e");
    }
  });
}

Stream<(int, ui.Image)> _loadGifThumbnails(String path, int count, int shortSide) async* {
  final (width, height, thumbnails) = await GifTranscoder.thumbnails(path, count, shortSide);
  for (final (i, pixels) in thumbnails.indexed) {
    final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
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
    yield (i, frame.image);
  }
}
