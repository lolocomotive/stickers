import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:stickers/src/checker_painter.dart';

/// A side or corner of the crop: -1 for the left or top, 1 for the right or bottom, 0 for neither.
typedef CropHandle = (int x, int y);

/// The math of a crop inside of content of a given [size], in the pixels of the content.
///
/// With a [ratio], crops always keep it. Otherwise their sides are independent.
@immutable
class CropGeometry {
  const CropGeometry(this.size, this.ratio);

  final Size size;
  final double? ratio;

  /// Crops are at least a few pixels large, and 1% of the content, which is the least the video encoder supports.
  Size get _minSize => Size(min(size.width, max(8, size.width * .01)), min(size.height, max(8, size.height * .01)));

  /// Moves [crop], which must not be larger than the content, inside of it.
  Rect moveInside(Rect crop) => Rect.fromLTWH(
    crop.left.clamp(0, max(0, size.width - crop.width)),
    crop.top.clamp(0, max(0, size.height - crop.height)),
    crop.width,
    crop.height,
  );

  /// Gives [crop] the [ratio] while keeping its area, as far as it fits in the content.
  Rect applyRatio(Rect crop) {
    final ratio = this.ratio;
    if (ratio == null) return crop;
    final width = min(sqrt(crop.width * crop.height * ratio), min(size.width, size.height * ratio));
    return moveInside(Rect.fromCenter(center: crop.center, width: width, height: width / ratio));
  }

  /// Makes [crop] larger by [factor] while [anchor] stays at the same place in it.
  ///
  /// Without a ratio, a side that can't grow anymore lets the other one continue, up to the whole content.
  Rect zoom(Rect crop, double factor, Offset anchor) {
    final minimum = _minSize;
    final double width, height;
    if (ratio == null) {
      width = (crop.width * factor).clamp(minimum.width, size.width);
      height = (crop.height * factor).clamp(minimum.height, size.height);
    } else {
      final largest = min(size.width / crop.width, size.height / crop.height);
      final smallest = max(minimum.width / crop.width, minimum.height / crop.height);
      final limited = min(max(factor, smallest), largest);
      width = crop.width * limited;
      height = crop.height * limited;
    }
    return moveInside(
      Rect.fromLTWH(
        anchor.dx - (anchor.dx - crop.left) * width / crop.width,
        anchor.dy - (anchor.dy - crop.top) * height / crop.height,
        width,
        height,
      ),
    );
  }

  /// Drags the side or corner of [crop] given by [handle] to [target]. The opposite one doesn't move.
  Rect resize(Rect crop, CropHandle handle, Offset target) {
    final (x, y) = handle;
    final minimum = _minSize;
    final ratio = this.ratio;
    if (ratio == null) {
      return Rect.fromLTRB(
        x < 0 ? target.dx.clamp(0, max(0, crop.right - minimum.width)) : crop.left,
        y < 0 ? target.dy.clamp(0, max(0, crop.bottom - minimum.height)) : crop.top,
        x > 0 ? target.dx.clamp(min(size.width, crop.left + minimum.width), size.width) : crop.right,
        y > 0 ? target.dy.clamp(min(size.height, crop.top + minimum.height), size.height) : crop.bottom,
      );
    }
    final draggedWidth = x < 0 ? crop.right - target.dx : target.dx - crop.left;
    final draggedHeight = y < 0 ? crop.bottom - target.dy : target.dy - crop.top;
    // When dragging a side, the other dimension grows in both directions.
    final availableWidth = x < 0 ? crop.right : (x > 0 ? size.width - crop.left : size.width);
    final availableHeight = y < 0 ? crop.bottom : (y > 0 ? size.height - crop.top : size.height);
    final wanted = switch (handle) {
      (_, 0) => draggedWidth,
      (0, _) => draggedHeight * ratio,
      // The closest point on the diagonal.
      _ => (draggedWidth * ratio + draggedHeight) / (ratio * ratio + 1) * ratio,
    };
    final largest = min(availableWidth, availableHeight * ratio);
    final smallest = max(minimum.width, minimum.height * ratio);
    final width = min(max(wanted, smallest), largest);
    final height = width / ratio;
    return moveInside(
      Rect.fromLTWH(
        x < 0 ? crop.right - width : (x > 0 ? crop.left : crop.center.dx - width / 2),
        y < 0 ? crop.bottom - height : (y > 0 ? crop.top : crop.center.dy - height / 2),
        width,
        height,
      ),
    );
  }

  /// Rotates [crop] along with the content, clockwise.
  Rect rotate(Rect crop, int quarterTurns) {
    var (rect, width, height) = (crop, size.width, size.height);
    for (var i = 0; i < quarterTurns % 4; i++) {
      rect = Rect.fromLTRB(height - rect.bottom, rect.left, height - rect.top, rect.right);
      (width, height) = (height, width);
    }
    return rect;
  }
}

/// Where the content is on the screen.
typedef _View = ({double scale, Offset origin});

/// Shows [child] and lets the user crop it.
///
/// The crop always fills the view. Dragging moves the content below it, pinching zooms, and dragging a side or corner
/// resizes it.
class CropView extends StatefulWidget {
  const CropView({
    super.key,
    required this.contentSize,
    required this.aspectRatio,
    required this.onCropChanged,
    required this.child,
    this.quarterTurns = 0,
    this.showChecker = false,
    this.onTap,
    this.overlay,
  });

  /// Size of the content in pixels, before it's rotated.
  final Size contentSize;

  /// Clockwise rotation of the content. Not limited to a full turn, so it's animated in the right direction.
  final int quarterTurns;

  /// Aspect ratio of the crop, or null if it's free.
  final double? aspectRatio;

  /// Receives the crop as fractions of the rotated content. May be called while building.
  final ValueChanged<Rect> onCropChanged;

  /// The content, which is stretched to its size on the screen.
  final Widget child;

  /// Whether to show a checkerboard where the content is transparent.
  final bool showChecker;

  final VoidCallback? onTap;

  /// Shown at the center of the crop. Can't be touched.
  final Widget? overlay;

  @override
  State<CropView> createState() => _CropViewState();
}

class _CropViewState extends State<CropView> with TickerProviderStateMixin {
  static const _padding = 32.0;

  /// How far from a side it can be dragged.
  static const _handleReach = 32.0;

  /// Distance from which a touch moves something, as it could be a tap until then.
  static const _slop = 6.0;

  /// The content zooms out when a side is dragged closer than this to the border of the view.
  static const _zoomOutMargin = 16.0;

  late final AnimationController _animation;
  late final Ticker _zoomOutTicker;
  Duration _lastTick = Duration.zero;

  /// The crop, in pixels of the rotated content.
  late Rect _crop;

  /// The crop last chosen by hand, which the aspect ratios are applied to. Trying them out thus loses nothing.
  late Rect _manualCrop;

  Size _viewport = Size.zero;
  _View _view = (scale: 1, origin: Offset.zero);

  /// What [_animation] starts from.
  Rect _cropBefore = Rect.zero;
  _View _viewBefore = (scale: 1, origin: Offset.zero);
  double _turnsBefore = 0;
  double _scaleBefore = 1;

  /// Touches in the order they started.
  final _pointers = <int, Offset>{};
  Offset _touchStart = Offset.zero;
  bool _hasMoved = false;
  bool _couldBeTap = false;

  /// The handle being dragged, if any.
  CropHandle? _handle;
  Rect _cropAtTouch = Rect.zero;

  /// From the finger to the handle.
  Offset _handleOffset = Offset.zero;

  Size get _size => widget.quarterTurns.isEven ? widget.contentSize : widget.contentSize.flipped;

  CropGeometry get _geometry => CropGeometry(_size, widget.aspectRatio);

  @override
  void initState() {
    super.initState();
    _animation = AnimationController(vsync: this, duration: const Duration(milliseconds: 250), value: 1)
      ..addListener(() => setState(() {}));
    _zoomOutTicker = createTicker(_zoomOut);
    _reset();
  }

  void _reset() {
    _manualCrop = Offset.zero & _size;
    _crop = _geometry.applyRatio(_manualCrop);
    _view = _fit(_crop);
    _notify();
  }

  @override
  void didUpdateWidget(CropView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.contentSize != oldWidget.contentSize) {
      _animation.value = 1;
      _reset();
      return;
    }
    final turns = widget.quarterTurns - oldWidget.quarterTurns;
    if (turns != 0) {
      final oldSize = oldWidget.quarterTurns.isEven ? oldWidget.contentSize : oldWidget.contentSize.flipped;
      final geometry = CropGeometry(oldSize, null);
      final scale = _view.scale;
      _crop = geometry.rotate(_crop, turns);
      _manualCrop = geometry.rotate(_manualCrop, turns);
      _view = _fit(_crop);
      _animateFrom(_crop, _view, turns: -turns / 4, scale: scale / _view.scale);
    }
    // Pages rotate the aspect ratio with the content, in which case the crop has it already.
    final ratio = widget.aspectRatio;
    final hasRatio = ratio != null && (_crop.width / _crop.height / ratio - 1).abs() < .001;
    if (ratio != oldWidget.aspectRatio && !hasRatio) {
      final (crop, view) = (_crop, _view);
      _crop = _geometry.applyRatio(_manualCrop);
      _view = _fit(_crop);
      _animateFrom(crop, view);
    }
    if (turns != 0 || ratio != oldWidget.aspectRatio) _notify();
  }

  @override
  void dispose() {
    _animation.dispose();
    _zoomOutTicker.dispose();
    super.dispose();
  }

  void _notify() {
    widget.onCropChanged(
      Rect.fromLTRB(
        (_crop.left / _size.width).clamp(0, 1),
        (_crop.top / _size.height).clamp(0, 1),
        (_crop.right / _size.width).clamp(0, 1),
        (_crop.bottom / _size.height).clamp(0, 1),
      ),
    );
  }

  void _animateFrom(Rect crop, _View view, {double turns = 0, double scale = 1}) {
    _cropBefore = crop;
    _viewBefore = view;
    _turnsBefore = turns;
    _scaleBefore = scale;
    _animation.forward(from: 0);
  }

  /// The view in which [crop] is centered and as large as possible.
  _View _fit(Rect crop) {
    final scale = min(
      max(1, _viewport.width - _padding * 2) / crop.width,
      max(1, _viewport.height - _padding * 2) / crop.height,
    );
    return (scale: scale, origin: _viewport.center(Offset.zero) - crop.center * scale);
  }

  static Offset _toContent(Offset position, _View view) => (position - view.origin) / view.scale;

  static Rect _toScreen(Rect rect, _View view) =>
      Rect.fromPoints(view.origin + rect.topLeft * view.scale, view.origin + rect.bottomRight * view.scale);

  /// The handle at [position], if any.
  CropHandle? _handleAt(Offset position) {
    int? side(double position, double start, double end) {
      // Leaves some space to move small crops.
      final reachInside = min(_handleReach, (end - start) / 4);
      if (position < start - _handleReach || position > end + _handleReach) return null;
      if (position <= start + reachInside) return -1;
      if (position >= end - reachInside) return 1;
      return 0;
    }

    final crop = _toScreen(_crop, _view);
    final x = side(position.dx, crop.left, crop.right);
    final y = side(position.dy, crop.top, crop.bottom);
    return x == null || y == null || (x == 0 && y == 0) ? null : (x, y);
  }

  void _onPointerDown(PointerDownEvent event) {
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length == 1) {
      _animation.value = 1;
      _touchStart = event.localPosition;
      _cropAtTouch = _crop;
      _handle = _handleAt(event.localPosition);
      _hasMoved = false;
      _couldBeTap = _handle == null;
    } else {
      _couldBeTap = false;
      // A pinch can start near a handle, but a handle that is already being dragged keeps going.
      if (!_hasMoved) _handle = null;
    }
    setState(() {});
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    final before = _pointers.values.take(2).toList();
    _pointers[event.pointer] = event.localPosition;
    final after = _pointers.values.take(2).toList();

    if (!_hasMoved) {
      if (after.length == 1 && (event.localPosition - _touchStart).distance < _slop) return;
      _hasMoved = true;
      _couldBeTap = false;
      if (_handle case (final x, final y)?) {
        final crop = _toScreen(_crop, _view);
        final handle = Offset(x < 0 ? crop.left : crop.right, y < 0 ? crop.top : crop.bottom);
        _handleOffset = handle - _touchStart;
      }
    }

    if (_handle != null) {
      if (event.pointer != _pointers.keys.first) return;
      setState(() => _crop = _resized(_view));
      _notify();
      if (!_zoomOutTicker.isActive) {
        _lastTick = Duration.zero;
        _zoomOutTicker.start();
      }
    } else if (after.length == 1) {
      _setCrop(_geometry.moveInside(_crop.shift(-(after[0] - before[0]) / _view.scale)));
    } else {
      final distance = (before[0] - before[1]).distance, newDistance = (after[0] - after[1]).distance;
      if (distance < 1 || newDistance < 1) return;
      final center = (before[0] + before[1]) / 2, newCenter = (after[0] + after[1]) / 2;
      final zoomed = _geometry.zoom(_crop, distance / newDistance, _toContent(center, _view));
      _setCrop(_geometry.moveInside(zoomed.shift(-(newCenter - center) / _view.scale)));
    }
  }

  /// Sets the crop, which stays in the center.
  void _setCrop(Rect crop) {
    setState(() {
      _crop = crop;
      _view = _fit(crop);
    });
    _notify();
  }

  /// Where the handle being dragged should be on the screen.
  Offset get _handleTarget => _pointers.values.first + _handleOffset;

  Rect _resized(_View view) => _geometry.resize(_cropAtTouch, _handle!, _toContent(_handleTarget, view));

  /// Shows more of the content while a handle is held at the border of the view.
  void _zoomOut(Duration elapsed) {
    final seconds = (elapsed - _lastTick).inMicroseconds / Duration.microsecondsPerSecond;
    _lastTick = elapsed;
    final (x, y) = _handle!;
    final target = _handleTarget;
    final isAtBorder =
        x < 0 && target.dx < _zoomOutMargin ||
        x > 0 && target.dx > _viewport.width - _zoomOutMargin ||
        y < 0 && target.dy < _zoomOutMargin ||
        y > 0 && target.dy > _viewport.height - _zoomOutMargin;
    if (!isAtBorder || seconds <= 0) return;

    // The opposite side stays where it is.
    final crop = _toScreen(_crop, _view);
    final anchor = Offset(
      x < 0 ? crop.right : (x > 0 ? crop.left : crop.center.dx),
      y < 0 ? crop.bottom : (y > 0 ? crop.top : crop.center.dy),
    );
    final factor = exp(-1.5 * seconds);
    final view = (scale: _view.scale * factor, origin: anchor + (_view.origin - anchor) * factor);
    final resized = _resized(view);
    // The content ends there.
    if (resized.width <= _crop.width && resized.height <= _crop.height) return;
    setState(() {
      _view = view;
      _crop = resized;
    });
    _notify();
  }

  /// Also called when the touch is cancelled.
  void _onPointerUp(PointerEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    final isFirst = _pointers.keys.first == event.pointer;
    _pointers.remove(event.pointer);
    if (_handle != null && isFirst) {
      _zoomOutTicker.stop();
      _handle = null;
      final view = _view;
      _view = _fit(_crop);
      _animateFrom(_crop, view);
    }
    if (_pointers.isEmpty) {
      if (_hasMoved) _manualCrop = _crop;
      if (_couldBeTap && event is PointerUpEvent) widget.onTap?.call();
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (_viewport != constraints.biggest) {
          _viewport = constraints.biggest;
          _view = _fit(_crop);
          _viewBefore = _fit(_cropBefore.isEmpty ? _crop : _cropBefore);
        }
        final t = Curves.easeInOutCubic.transform(_animation.value);
        final view = t == 1
            ? _view
            : (
                scale: _viewBefore.scale + (_view.scale - _viewBefore.scale) * t,
                origin: Offset.lerp(_viewBefore.origin, _view.origin, t)!,
              );
        final crop = _toScreen(t == 1 ? _crop : Rect.lerp(_cropBefore, _crop, t)!, view);
        final content = _toScreen(Offset.zero & _size, view);
        final visible = content.intersect(Offset.zero & _viewport);

        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerUp,
          onPointerCancel: _onPointerUp,
          child: Stack(
            clipBehavior: Clip.none,
            fit: StackFit.expand,
            children: [
              Transform.rotate(
                angle: _turnsBefore * (1 - t) * 2 * pi,
                child: Transform.scale(
                  scale: _scaleBefore + (1 - _scaleBefore) * t,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      if (widget.showChecker && !visible.isEmpty)
                        Positioned.fromRect(
                          rect: visible,
                          child: CustomPaint(painter: CheckerPainter(context)),
                        ),
                      Positioned.fromRect(
                        rect: content,
                        child: RotatedBox(quarterTurns: widget.quarterTurns % 4, child: widget.child),
                      ),
                      Positioned.fill(
                        child: TweenAnimationBuilder(
                          tween: Tween<double>(end: _pointers.isEmpty ? 200 : 50),
                          duration: const Duration(milliseconds: 150),
                          builder: (context, alpha, _) => CustomPaint(
                            painter: _CropPainter(
                              crop: crop,
                              maskColor: colors.surface.withAlpha(alpha.round()),
                              color: colors.primary,
                              showGrid: _pointers.isNotEmpty,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (widget.overlay case final overlay?)
                Positioned(
                  left: crop.center.dx,
                  top: crop.center.dy,
                  child: FractionalTranslation(
                    translation: const Offset(-.5, -.5),
                    child: IgnorePointer(child: overlay),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Paints the border and handles of the crop, and darkens everything around it.
class _CropPainter extends CustomPainter {
  const _CropPainter({required this.crop, required this.maskColor, required this.color, required this.showGrid});

  final Rect crop;
  final Color maskColor;
  final Color color;
  final bool showGrid;

  @override
  void paint(Canvas canvas, Size size) {
    // Larger than the view, as this is also painted while it rotates.
    final mask = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect((Offset.zero & size).inflate(size.longestSide * 2))
      ..addRect(crop);
    canvas.drawPath(mask, Paint()..color = maskColor);

    final lines = Paint()
      ..color = color.withAlpha(100)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    canvas.drawRect(crop, lines);
    if (showGrid) {
      lines.strokeWidth = 1;
      for (final fraction in const [1 / 3, 2 / 3]) {
        final x = crop.left + crop.width * fraction, y = crop.top + crop.height * fraction;
        canvas.drawLine(Offset(x, crop.top), Offset(x, crop.bottom), lines);
        canvas.drawLine(Offset(crop.left, y), Offset(crop.right, y), lines);
      }
    }

    final handles = Paint()
      ..color = color
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final length = min(24.0, crop.shortestSide / 4);
    for (final (corner, x, y) in [
      (crop.topLeft, 1, 1),
      (crop.topRight, -1, 1),
      (crop.bottomLeft, 1, -1),
      (crop.bottomRight, -1, -1),
    ]) {
      final path = Path()
        ..moveTo(corner.dx + length * x, corner.dy)
        ..lineTo(corner.dx, corner.dy)
        ..lineTo(corner.dx, corner.dy + length * y);
      canvas.drawPath(path, handles);
    }
    final across = Offset(length / 2, 0), down = Offset(0, length / 2);
    for (final (center, direction) in [
      (crop.topCenter, across),
      (crop.bottomCenter, across),
      (crop.centerLeft, down),
      (crop.centerRight, down),
    ]) {
      canvas.drawLine(center - direction, center + direction, handles);
    }
  }

  @override
  bool shouldRepaint(_CropPainter oldDelegate) =>
      oldDelegate.crop != crop ||
      oldDelegate.maskColor != maskColor ||
      oldDelegate.color != color ||
      oldDelegate.showGrid != showGrid;
}
