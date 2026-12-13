import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Vertices, VertexMode;

import 'package:flutter/material.dart' hide Image;

/// Paints a checkerboard below an image to indicate transparency.
class CheckerPainter extends CustomPainter {
  CheckerPainter(BuildContext context, {this.sizeCallback})
    : _colors = _checkerColors(context),
      _screen = MediaQuery.sizeOf(context);

  final (Color, Color) _colors;
  final Size _screen;
  final Function(Size)? sizeCallback;

  @override
  void paint(Canvas canvas, Size size) {
    if (sizeCallback != null) sizeCallback!(size);
    _paint(canvas, Offset.zero & size, _colors, _screen);
  }

  @override
  bool shouldRepaint(covariant CheckerPainter oldDelegate) =>
      oldDelegate._colors != _colors || oldDelegate._screen != _screen || oldDelegate.sizeCallback != sizeCallback;

  /// Paints a checkerboard on [rect], which [canvas] stays clipped to.
  static void checkerPainter(Canvas canvas, Rect rect, BuildContext context) {
    canvas.clipRect(rect);
    _paint(canvas, rect, _checkerColors(context), MediaQuery.sizeOf(context));
  }

  /// The colors of the background and of the squares on it.
  static (Color, Color) _checkerColors(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final light = Theme.of(context).brightness == Brightness.light;
    return (
      Color.lerp(scheme.primary, scheme.surface, light ? .9 : .95)!,
      Color.lerp(scheme.primary, scheme.surface, light ? .8 : .9)!,
    );
  }

  static const double _squareSize = 10;

  static void _paint(Canvas canvas, Rect rect, (Color, Color) colors, Size screen) {
    final (background, squares) = colors;
    canvas.drawRect(rect, Paint()..color = background);

    // Clamp to screen area for performance reasons.
    // Not optimal since canvas is still bigger than display area
    // Not something I can fix here tho
    final area = Rect.fromLTRB(
      max(rect.left, 0),
      max(rect.top, 0),
      min(screen.width, rect.right),
      min(screen.height, rect.bottom),
    );
    if (area.isEmpty) return;
    canvas.drawVertices(_squares(area), BlendMode.dst, Paint()..color = squares);
  }

  /// The squares of the last areas, as thumbnails of the same size share them and repaint with each frame.
  static final _cache = <Rect, Vertices>{};

  /// All squares in [area] as a single mesh, which is a lot cheaper to draw than one rectangle each.
  static Vertices _squares(Rect area) {
    final cached = _cache[area];
    if (cached != null) return cached;

    final positions = <double>[];
    var row = 0;
    for (var top = area.top; top < area.bottom; top += _squareSize) {
      final bottom = min(top + _squareSize, area.bottom);
      for (var left = area.left + row * _squareSize; left < area.right; left += _squareSize * 2) {
        final right = min(left + _squareSize, area.right);
        positions.addAll([left, top, right, top, left, bottom, right, top, right, bottom, left, bottom]);
      }
      row = 1 - row;
    }
    if (_cache.length >= 8) _cache.remove(_cache.keys.first)!.dispose();
    return _cache[area] = Vertices.raw(VertexMode.triangles, Float32List.fromList(positions));
  }
}
