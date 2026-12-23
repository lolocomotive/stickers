import 'dart:io';
import 'dart:math';

import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:stickers/src/dialogs/keyboard_gif_sheet.dart';

import 'fakes.dart';
import 'log.dart';
import 'media.dart';

/// Something on the screen that reacts to the user.
class _Target {
  _Target(this.element, this.position, this.label, {this.canTap = false, this.canHold = false, this.canDrag = false});

  final Element element;

  /// A point where it isn't covered by something else.
  final Offset position;
  final String label;
  final bool canTap, canHold, canDrag;
}

/// Uses the app at random, until it's stopped.
///
/// It prefers what it used the least, to get everywhere. What it does only depends on the seed, but as the app takes a
/// different time to react in each run, the same seed doesn't always lead to the same result.
class Monkey {
  Monkey(this._media, this._random);

  final Media _media;
  final Random _random;

  final _uses = <String, int>{};
  final _pages = <String>{};
  int _pointer = 1 << 20;

  WidgetsBinding get _binding => WidgetsBinding.instance;

  RenderView get _view => _binding.renderViews.first;

  Size get _screen => _view.size;

  Future<void> run() async {
    while (_binding.rootElement == null) {
      await _wait(100);
    }
    await _wait(2000);
    for (var step = 1; !isRestarting; step++) {
      log("step $step");
      try {
        await _act();
      } catch (e, st) {
        // Thrown by something in the app that was called directly.
        reportError(e, st);
      }
      // Sometimes too fast for animations and tasks to finish.
      await _wait(_random.nextInt(4) == 0 ? 0 : 100 + _random.nextInt(600));
    }
  }

  Future<void> _wait(int milliseconds) => Future.delayed(Duration(milliseconds: milliseconds));

  T _choose<T>(List<T> list) => list[_random.nextInt(list.length)];

  Future<void> _act() async {
    final targets = _findTargets();
    final kind = _random.nextInt(100);
    // Without targets, something in the way is broken.
    if (kind < 5 || targets.isEmpty) {
      log("back");
      // Not between opening a page and its first frame, which Flutter doesn't expect.
      await _binding.endOfFrame.timeout(const Duration(seconds: 1), onTimeout: () {});
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      await _binding.handlePopRoute();
    } else if (kind < 8) {
      log("pinch");
      await _pinch();
    } else if (kind < 11) {
      final position = _anywhere();
      log("tap at ${_format(position)}");
      await _tap(position);
    } else if (kind < 15) {
      final start = _anywhere(), end = _anywhere();
      log("drag from ${_format(start)} to ${_format(end)}");
      await _drag(start, end);
    } else if (kind < 16) {
      log("share a file with the app");
      sharedMedia.add(await shareWithApp(_media, _random));
    } else if (kind < 17) {
      await _rotate();
    } else {
      await _use(_chooseTarget(targets));
    }
  }

  Future<void> _rotate() {
    final orientation = _choose([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
    ]);
    log("rotate to ${orientation.name}");
    return SystemChrome.setPreferredOrientations([orientation]);
  }

  _Target _chooseTarget(List<_Target> targets) {
    final weights = [for (final target in targets) 1 / (1 + (_uses[target.label] ?? 0))];
    var left = _random.nextDouble() * weights.reduce((a, b) => a + b);
    for (final (i, weight) in weights.indexed) {
      left -= weight;
      if (left <= 0) return targets[i];
    }
    return targets.last;
  }

  Future<void> _use(_Target target) async {
    _uses.update(target.label, (count) => count + 1, ifAbsent: () => 1);
    final element = target.element;
    if (element is StatefulElement && element.state is EditableTextState) {
      return _type(element.state as EditableTextState, target);
    }
    if (element.findAncestorWidgetOfExactType<KeyboardGifSheet>() != null && _random.nextBool()) {
      return _insertGif(target);
    }
    final actions = [
      if (target.canTap) ...["tap", "tap", "tap", "tap", "tap twice"],
      if (target.canHold) "hold",
      if (target.canDrag) "drag",
    ];
    final action = _choose(actions);
    log("$action ${target.label}");
    switch (action) {
      case "tap":
        await _tap(target.position);
      case "tap twice":
        await _tap(target.position);
        await _wait(_random.nextInt(150));
        await _tap(target.position);
      case "hold":
        // May continue as a drag, which selects or reorders.
        await _drag(
          target.position,
          _random.nextBool() ? target.position : _anywhere(),
          hold: const Duration(milliseconds: 700),
        );
      case "drag":
        final distance = Offset.fromDirection(_random.nextDouble() * 2 * pi, 20 + _random.nextDouble() * 300);
        await _drag(target.position, target.position + distance);
    }
  }

  Future<void> _type(EditableTextState field, _Target target) async {
    await _tap(target.position);
    await _wait(300);
    if (!field.mounted) return;
    final text = _choose([...nastyTexts, "Fuzz", "${_random.nextInt(1000)}", "#FF${_random.nextInt(999999)}"]);
    log("type into ${target.label}");
    field.userUpdateTextEditingValue(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      ),
      SelectionChangedCause.keyboard,
    );
    if (_random.nextBool()) {
      await _wait(50);
      if (field.mounted) field.performAction(TextInputAction.done);
    }
  }

  /// Like KeyboardGifInput.kt when the user chooses a GIF with the keyboard.
  Future<void> _insertGif(_Target target) async {
    final path = await _media.pick(MediaKind.gif);
    final gif = await File(path).rename("$path.gif");
    log("insert a GIF into ${target.label}");
    const codec = StandardMethodCodec();
    ServicesBinding.instance.channelBuffers.push(
      "de.loicezt.stickers/keyboard_gif",
      codec.encodeMethodCall(MethodCall("received", gif.path)),
      (_) {},
    );
  }

  // Gestures

  Offset _anywhere() => Offset(_random.nextDouble() * _screen.width, _random.nextDouble() * _screen.height);

  String _format(Offset position) => "${position.dx.round()},${position.dy.round()}";

  void _send(PointerEvent event) => _binding.handlePointerEvent(event);

  Duration get _now => Duration(microseconds: DateTime.now().microsecondsSinceEpoch);

  Future<void> _tap(Offset position) => _drag(position, position, steps: 1);

  Future<void> _drag(Offset start, Offset end, {int? steps, Duration hold = Duration.zero}) =>
      _move([(start, end)], steps ?? 3 + _random.nextInt(25), hold);

  Future<void> _pinch() {
    final center = _anywhere();
    Offset around() => center + Offset.fromDirection(_random.nextDouble() * 2 * pi, 10 + _random.nextDouble() * 150);
    return _move([(around(), around()), (around(), around())], 5 + _random.nextInt(25), Duration.zero);
  }

  /// Moves a finger along each of [paths] at the same time.
  Future<void> _move(List<(Offset, Offset)> paths, int steps, Duration hold) async {
    final viewId = _view.flutterView.viewId;
    final first = _pointer;
    _pointer += paths.length;
    final positions = [for (final (start, _) in paths) start];
    for (final (i, position) in positions.indexed) {
      _send(PointerDownEvent(viewId: viewId, pointer: first + i, position: position, timeStamp: _now));
    }
    await _wait(40 + hold.inMilliseconds);
    for (var step = 1; step <= steps; step++) {
      for (final (i, (start, end)) in paths.indexed) {
        final position = Offset.lerp(start, end, step / steps)!;
        if (position == positions[i]) continue;
        _send(
          PointerMoveEvent(
            viewId: viewId,
            pointer: first + i,
            position: position,
            delta: position - positions[i],
            timeStamp: _now,
          ),
        );
        positions[i] = position;
      }
      await _wait(12);
    }
    for (final (i, position) in positions.indexed) {
      // Android takes gestures over, for example when the user goes back with one.
      _send(
        _random.nextInt(40) == 0
            ? PointerCancelEvent(viewId: viewId, pointer: first + i, position: position, timeStamp: _now)
            : PointerUpEvent(viewId: viewId, pointer: first + i, position: position, timeStamp: _now),
      );
    }
  }

  // Looking at the screen

  List<_Target> _findTargets() {
    final targets = <_Target>[];
    void visit(Element element) {
      final widget = element.widget;
      _visitPage(widget);
      final target = switch (widget) {
        EditableText() => _createTarget(element, canTap: true),
        Slider() => _createTarget(element, canTap: true, canDrag: true),
        RawGestureDetector(:final gestures) => _createTarget(
          element,
          canTap: gestures.containsKey(TapGestureRecognizer),
          canHold: gestures.containsKey(LongPressGestureRecognizer),
          canDrag: gestures.keys.any(
            (type) =>
                type == PanGestureRecognizer ||
                type == ScaleGestureRecognizer ||
                type == HorizontalDragGestureRecognizer ||
                type == VerticalDragGestureRecognizer,
          ),
        ),
        _ => null,
      };
      if (target != null) targets.add(target);
      element.visitChildren(visit);
    }

    visit(_binding.rootElement!);
    return targets;
  }

  /// Logs each page the first time it's seen, to know what was covered.
  void _visitPage(Widget widget) {
    final name = "${widget.runtimeType}";
    if (!RegExp(r"^[A-Z]\w+(Page|Dialog|Sheet|Panel|Trimmer)$").hasMatch(name)) return;
    if (_pages.add(name)) log("reached $name");
  }

  _Target? _createTarget(Element element, {bool canTap = false, bool canHold = false, bool canDrag = false}) {
    if (!canTap && !canHold && !canDrag) return null;
    final box = element.renderObject;
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final visible = MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    ).intersect(Offset.zero & _screen);
    if (!visible.isFinite || visible.width < 1 || visible.height < 1) return null;
    final position = Offset(
      visible.left + visible.width * (.1 + .8 * _random.nextDouble()),
      visible.top + visible.height * (.1 + .8 * _random.nextDouble()),
    );
    final result = HitTestResult();
    try {
      _binding.hitTestInView(result, position, _view.flutterView.viewId);
    } on FlutterError {
      return null; // An earlier error in the layout, which was already reported.
    }
    if (!result.path.any((entry) => _isWithin(entry.target, box))) return null;
    return _Target(
      element,
      position,
      _describe(element),
      canTap: canTap,
      canHold: canHold,
      canDrag: canDrag,
    );
  }

  bool _isWithin(Object target, RenderObject ancestor) {
    for (RenderObject? object = target is RenderObject ? target : null; object != null; object = object.parent) {
      if (identical(object, ancestor)) return true;
    }
    return false;
  }

  /// Names [element] by the page it's on, and the first text or icon in it.
  String _describe(Element element) {
    String? content;
    void visit(Element element) {
      if (content != null) return;
      content = switch (element.widget) {
        Text(:final data?) => '"${data.length > 30 ? data.substring(0, 30) : data}"'.replaceAll("\n", " "),
        Icon(:final icon?) => "icon ${icon.codePoint.toRadixString(16)}",
        _ => null,
      };
      element.visitChildren(visit);
    }

    visit(element);
    String? page;
    final parents = <String>[];
    element.visitAncestorElements((ancestor) {
      final name = "${ancestor.widget.runtimeType}";
      if (parents.length < 2 && !name.startsWith("_") && !_isGeneric(name)) parents.add(name);
      if (RegExp(r"(Page|Dialog|Sheet)$").hasMatch(name)) page = name;
      return page == null;
    });
    return "${content ?? parents.join(" in ")} on ${page ?? "unknown page"}";
  }

  static bool _isGeneric(String name) => const {
    "GestureDetector",
    "Semantics",
    "MouseRegion",
    "Focus",
    "Actions",
    "Padding",
    "Center",
    "Builder",
    "Listener",
    "SizedBox",
    "Stack",
    "Positioned",
    "Column",
    "Row",
    "Expanded",
    "KeyedSubtree",
    "RepaintBoundary",
    "DefaultSelectionStyle",
  }.contains(name);
}
