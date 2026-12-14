import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Lets drags start at the edges of the screen over [child], where Android would otherwise go back.
///
/// Only one can be on screen at a time.
class BackGestureExclusion extends StatefulWidget {
  final Widget child;

  const BackGestureExclusion({super.key, required this.child});

  @override
  State<BackGestureExclusion> createState() => _BackGestureExclusionState();
}

class _BackGestureExclusionState extends State<BackGestureExclusion> {
  static const _methodChannel = MethodChannel('de.loicezt.stickers/methods');

  /// The one whose area is excluded.
  static _BackGestureExclusionState? _active;

  ModalRoute<Object?>? _route;
  Rect? _excluded;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Also called when another page covers this one.
    final route = ModalRoute.of(context);
    if (route != _route) {
      _route?.animation?.removeStatusListener(_onRouteAnimation);
      _route = route;
      route?.animation?.addStatusListener(_onRouteAnimation);
    }
    _scheduleUpdate();
  }

  @override
  void dispose() {
    _route?.animation?.removeStatusListener(_onRouteAnimation);
    _exclude(null);
    super.dispose();
  }

  /// The page moves until then.
  void _onRouteAnimation(AnimationStatus status) {
    if (status.isCompleted) _scheduleUpdate();
  }

  void _scheduleUpdate() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    if (!(_route?.isCurrent ?? true)) return _exclude(null);
    _exclude(box.localToGlobal(Offset.zero) & box.size);
  });

  void _exclude(Rect? area) {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    if (area == null ? _active != this : (_active == this && _excluded == area)) return;
    _active = area == null ? null : this;
    _excluded = area;
    // The context can't be used while being disposed.
    final ratio = area == null ? 1 : View.of(context).devicePixelRatio;
    _methodChannel
        .invokeMethod<void>(
          'excludeBackGesture',
          area == null ? null : [area.left, area.top, area.right, area.bottom].map((e) => (e * ratio).round()).toList(),
        )
        .catchError((Object e) => debugPrint("Couldn't exclude the back gesture: $e"));
  }

  @override
  Widget build(BuildContext context) => NotificationListener<SizeChangedLayoutNotification>(
    onNotification: (_) {
      _scheduleUpdate();
      return false;
    },
    child: SizeChangedLayoutNotifier(child: widget.child),
  );
}
