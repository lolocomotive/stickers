import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:stickers/src/telemetry/telemetry.dart';

/// Seguimiento automático de pantallas y diálogos: visitas, carga, permanencia y fluidez.
/// El nombre es el del widget de la app que muestra la ruta (p. ej. `CropPage`).
class ScreenTracker extends NavigatorObserver {
  ScreenTracker() {
    SchedulerBinding.instance.addTimingsCallback(_onFrames);
    // Al irse a segundo plano se cierran las medidas y se reabren al volver.
    _lifecycle = AppLifecycleListener(
      onHide: () {
        Telemetry.event('app_background');
        _close();
        _hidden = true;
      },
      onShow: () {
        _hidden = false;
        Telemetry.event('app_foreground');
        _update();
      },
    );
  }

  static const _slow = Duration(milliseconds: 32);
  static const _frozen = Duration(milliseconds: 700);

  final List<Route<dynamic>> _routes = [];
  final Expando<String> _names = Expando();
  final Map<Route<dynamic>, Stopwatch> _loading = {};

  late final AppLifecycleListener _lifecycle;
  Route<dynamic>? _current;
  final Stopwatch _since = Stopwatch();
  int _count = 0, _slowCount = 0, _frozenCount = 0;
  bool _pending = false;
  bool _hidden = false;

  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_onFrames);
    _lifecycle.dispose();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.add(route);
    _loading[route] = Stopwatch()..start();
    _update();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _forget(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _forget(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final i = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (i >= 0 && newRoute != null) _routes[i] = newRoute;
    _update();
  }

  void _forget(Route<dynamic> route) {
    _routes.remove(route);
    _loading.remove(route);
    _update();
  }

  /// Se espera al siguiente fotograma: la ruta ya está construida y las operaciones en cadena
  /// (p. ej. pushNamedAndRemoveUntil) han terminado.
  void _update() {
    if (_pending) return;
    _pending = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      final top = _routes.isEmpty ? null : _routes.last;
      if (top == null || _hidden) return;
      final name = _names[top] ??= _nameOf(top);
      final load = _loading.remove(top);
      if (load != null) Telemetry.perf('screen_load', load.elapsedMilliseconds, {'screen': name});
      if (identical(top, _current)) return;
      _close();
      _current = top;
      _since
        ..reset()
        ..start();
      Telemetry.screen = name;
      Telemetry.event('screen_view', {'screen': name});
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _close() {
    final current = _current;
    if (current == null) return;
    Telemetry.perf('screen_time', _since.elapsedMilliseconds, {
      'screen': _names[current],
      'frames': _count,
      'slow_frames': _slowCount,
      'frozen_frames': _frozenCount,
    });
    _current = null;
    _count = _slowCount = _frozenCount = 0;
  }

  void _onFrames(List<FrameTiming> timings) {
    for (final t in timings) {
      _count++;
      final total = t.totalSpan;
      if (total > _frozen) {
        _frozenCount++;
      } else if (total > _slow) {
        _slowCount++;
      }
    }
  }

  static final _screenWidget = RegExp(r'^_?[A-Z]\w*(Page|Dialog|Selector)$');
  static const _ignored = {'AlertDialog', 'Dialog', 'SimpleDialog', 'QualitySelector'};

  String _nameOf(Route<dynamic> route) {
    String? found;
    var alert = false;
    void visit(Element element) {
      if (found != null) return;
      final type = element.widget.runtimeType.toString();
      if (_screenWidget.hasMatch(type) && !_ignored.contains(type)) {
        found = type;
        return;
      }
      if (type == 'AlertDialog') alert = true;
      element.visitChildren(visit);
    }

    final context = route is ModalRoute ? route.subtreeContext : null;
    if (context is Element) visit(context);
    return found ?? (alert ? 'AlertDialog' : route.settings.name ?? (route is PageRoute ? 'pantalla' : 'dialogo'));
  }
}
