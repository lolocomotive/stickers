import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/src/telemetry/event_queue.dart';
import 'package:stickers/src/telemetry/loki_payload.dart';
import 'package:stickers/src/telemetry/redactor.dart';

/// Errores, acciones del usuario y rendimiento hacia Loki/Grafana. Sin token de envío (o con el
/// ajuste desactivado) todas las llamadas son inocuas. Registrar nunca lanza excepciones.
class Telemetry {
  Telemetry._();

  static const _channel = MethodChannel('de.loicezt.stickers/telemetry');
  static const _prefEnabled = 'telemetry.enabled';
  static const _prefDevice = 'telemetry.device_id';
  static const _maxMessage = 2000;
  static const _maxStack = 8000;
  static const _trailSize = 20;

  /// Máximo de repeticiones del mismo error por hora.
  static const _maxRepeats = 5;

  /// Loki rechaza eventos de más de 7 días.
  static const _maxAge = Duration(days: 6);

  static EventQueue? _queue;
  static String _url = '';
  static String _token = '';
  static Map<String, Object?> _context = {};
  static bool _enabled = true;

  /// Hasta que [init] termina, los eventos esperan en memoria.
  static bool _starting = false;
  static final List<Map<String, Object?>> _early = [];

  static final Queue<String> _trail = Queue();
  static final Map<String, List<int>> _repeats = {};
  static String screen = 'inicio';

  static Timer? _timer;
  static bool _uploading = false;
  static Duration _backoff = const Duration(minutes: 1);
  static AppLifecycleListener? _lifecycle;

  static bool get _active => _enabled && (_starting || _queue != null);

  static bool get enabled => _enabled;

  /// Captura los errores no controlados. Llamar lo antes posible en `main`.
  static void installErrorHandlers() {
    _starting = true;
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      previous?.call(details);
      if (details.silent) return;
      _problem('crash', 'error', 'Flutter', details.context?.toString() ?? '', details.exception, details.stack);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      _problem('crash', 'fatal', 'Uncaught', 'Excepción no controlada', error, stack);
      return false; // se sigue imprimiendo en logcat
    };
  }

  static Future<void> init() async {
    try {
      final info = await _channel.invokeMapMethod<String, Object?>('info');
      _url = info?['url'] as String? ?? '';
      _token = info?['token'] as String? ?? '';
      if (_url.isEmpty || _token.isEmpty) return;

      final prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(_prefEnabled) ?? true;
      var device = prefs.getString(_prefDevice);
      if (device == null) {
        device = _randomId();
        await prefs.setString(_prefDevice, device);
      }
      _context = {
        'build': kReleaseMode ? 'release' : 'debug',
        'version': info?['version'],
        'session': _randomId(),
        'device': device,
        'model': info?['model'],
        'android': info?['android'],
        'network': info?['network'],
      };
      final dir = await getApplicationSupportDirectory();
      await dir.create(recursive: true);
      _queue = EventQueue(File('${dir.path}/telemetry.jsonl'));
      if (!_enabled) return;

      for (final event in _early) {
        _write(event);
      }
      for (final exit in (info?['exits'] as List?) ?? const []) {
        _nativeExit((exit as Map).cast<String, Object?>());
      }
      _channel.setMethodCallHandler((call) async {
        if (call.method != 'nativeError') return;
        final e = (call.arguments as Map).cast<String, Object?>();
        _problem('error', e['level'] as String? ?? 'error', e['tag'] as String? ?? 'Android',
            e['message'] as String? ?? '', null, null,
            nativeStack: e['stack'] as String?);
      });
      _lifecycle = AppLifecycleListener(onPause: upload, onResume: _refreshNetwork);
      _schedule(const Duration(seconds: 10));
    } catch (e) {
      debugPrint('Telemetría no disponible: $e');
    } finally {
      _starting = false;
      _early.clear();
    }
  }

  static Future<void> setEnabled(bool value) async {
    _enabled = value;
    if (!value) {
      _timer?.cancel();
      _queue?.clear();
      _trail.clear();
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefEnabled, value);
  }

  static void error(String tag, String message, [Object? error, StackTrace? stack]) {
    debugPrint('[$tag] $message ${error ?? ''}');
    _problem('error', 'error', tag, message, error, stack);
  }

  static void warn(String tag, String message, [Object? error, StackTrace? stack]) {
    debugPrint('[$tag] $message ${error ?? ''}');
    _problem('error', 'warn', tag, message, error, stack);
  }

  /// Acción del usuario o hito de la app.
  static void event(String name, [Map<String, Object?> fields = const {}]) {
    if (!_active) return;
    final data = _clean(fields);
    _trail.addLast('$screen: ${[name, data['target'], data['detail']].whereType<Object>().join(' ')}');
    while (_trail.length > _trailSize) {
      _trail.removeFirst();
    }
    _enqueue('event', 'info', {...data, 'name': name});
  }

  /// El usuario ha usado el control [target] (p. ej. "recorte.hecho"). Nunca lleva texto del usuario.
  static void tap(String target, [Map<String, Object?> fields = const {}]) =>
      event('tap', {...fields, 'target': target});

  /// Medida de rendimiento ya calculada.
  static void perf(String name, int ms, [Map<String, Object?> fields = const {}]) {
    if (!_active) return;
    _enqueue('perf', 'info', {..._clean(fields), 'name': name, 'ms': ms});
  }

  /// Cronómetro de una herramienta.
  static Span span(String op) => Span._(op);

  /// Mide [task] como la herramienta [op]. Si falla la marca como fallida y relanza el error.
  static Future<T> measure<T>(String op, Future<T> Function() task, [Map<String, Object?> fields = const {}]) async {
    final s = Span._(op);
    var ok = false;
    try {
      final result = await task();
      ok = true;
      return result;
    } finally {
      s.end(ok, fields);
    }
  }

  /// Identifica "el mismo error": tag, tipo de excepción y primer punto propio de la traza.
  static String fingerprint(String tag, String message, Object? error, [String? stack]) {
    final own = stack?.split('\n').where((l) => l.contains('package:stickers/') && !l.contains('/telemetry/'));
    final frame = own == null || own.isEmpty ? null : own.first.replaceFirst(RegExp(r'^#\d+\s+'), '');
    final key = [
      tag,
      if (error != null) error.runtimeType.toString(),
      frame ?? message.replaceAll(RegExp(r'\d+|<id>'), '#'),
    ].join('|');
    // FNV-1a: estable entre ejecuciones y versiones de Dart
    var hash = 0x811c9dc5;
    for (final unit in key.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16);
  }

  @visibleForTesting
  static bool allow(String fingerprint, int now) {
    final window = _repeats[fingerprint];
    if (window == null || now - window[0] > const Duration(hours: 1).inMilliseconds) {
      _repeats[fingerprint] = [now, 1];
      return true;
    }
    return ++window[1] <= _maxRepeats;
  }

  static void _problem(String kind, String level, String tag, String message, Object? error, StackTrace? stack,
      {String? nativeStack}) {
    if (!_active) return;
    try {
      final text = _clip(Redactor.redact(error == null ? message : '$message: $error'), _maxMessage);
      final trace = nativeStack ?? stack?.toString();
      final id = fingerprint(tag, text, error, trace);
      if (!allow(id, DateTime.now().millisecondsSinceEpoch)) return;
      _enqueue(kind, level, {
        'tag': tag,
        'message': text,
        'fingerprint': id,
        if (error != null) 'exception': error.runtimeType.toString(),
        if (trace != null) 'stack': _clip(Redactor.redact(trace), _maxStack),
        'trail': _trail.join(' > '),
      });
    } catch (e) {
      debugPrint('No se pudo registrar el error: $e');
    }
  }

  /// ANR y cierres de ejecuciones anteriores, que recoge el lado Android.
  static void _nativeExit(Map<String, Object?> exit) {
    final message = _clip(Redactor.redact(exit['message'] as String?), _maxMessage);
    final stack = exit['stack'] as String?;
    _write({
      'kind': exit['kind'] ?? 'crash',
      'level': 'fatal',
      'ts': exit['ts'],
      'screen': 'desconocida',
      'tag': 'ProcessExit',
      'message': message,
      'fingerprint': fingerprint('ProcessExit', message, null),
      if (stack != null) 'stack': _clip(Redactor.redact(stack), _maxStack),
    });
  }

  static void _enqueue(String kind, String level, Map<String, Object?> fields) {
    final event = {
      'screen': screen,
      ...fields,
      'kind': kind,
      'level': level,
      'ts': DateTime.now().millisecondsSinceEpoch,
    };
    if (_queue == null || _starting) {
      if (_early.length < 100) _early.add(event);
      return;
    }
    _write(event);
    _schedule(const Duration(seconds: 30));
  }

  static void _write(Map<String, Object?> event) {
    try {
      _queue?.add(jsonEncode({..._context, ...event}));
    } catch (e) {
      debugPrint('No se pudo encolar: $e');
    }
  }

  /// El retraso agrupa eventos en un solo envío.
  static void _schedule(Duration delay) {
    if (_url.isEmpty || (_timer?.isActive ?? false)) return;
    _timer = Timer(delay, upload);
  }

  /// Envía la cola por lotes; solo borra lo que el servidor aceptó (o rechazó sin remedio).
  static Future<void> upload() async {
    final queue = _queue;
    if (queue == null || _url.isEmpty || !_enabled || _uploading) return;
    _uploading = true;
    _timer?.cancel();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    var retry = false;
    try {
      while (_enabled) {
        // Muy por debajo del límite de 1 MB del gateway
        final batch = queue.peek(100, 200000);
        if (batch.isEmpty) break;
        final oldest = DateTime.now().subtract(_maxAge).millisecondsSinceEpoch;
        final fresh = batch.where((line) => _timestamp(line) >= oldest).toList();
        if (fresh.isNotEmpty) {
          final request = await client.postUrl(Uri.parse(LokiPayload.pushUrl(_url)));
          request.headers
            ..set(HttpHeaders.authorizationHeader, 'Bearer $_token')
            ..contentType = ContentType.json;
          request.add(utf8.encode(LokiPayload.build(fresh)));
          final response = await request.close().timeout(const Duration(seconds: 30));
          await response.drain<void>();
          // 400 = lote inválido (se descarta). El resto de fallos se reintentan.
          if (response.statusCode >= 300 && response.statusCode != 400) {
            retry = true;
            break;
          }
        }
        queue.remove(batch);
      }
    } catch (e) {
      debugPrint('Sin conexión con Loki: $e');
      retry = true;
    } finally {
      client.close();
      _uploading = false;
    }
    if (retry) {
      _schedule(_backoff);
      _backoff = Duration(minutes: min(30, _backoff.inMinutes * 2));
    } else {
      _backoff = const Duration(minutes: 1);
    }
  }

  static Future<void> _refreshNetwork() async {
    try {
      _context['network'] = await _channel.invokeMethod<String>('network');
    } catch (_) {}
  }

  static int _timestamp(String line) {
    try {
      return (jsonDecode(line) as Map)['ts'] as int;
    } catch (_) {
      return 0;
    }
  }

  static Map<String, Object?> _clean(Map<String, Object?> fields) => {
        for (final e in fields.entries)
          if (e.value != null)
            e.key: e.value is num || e.value is bool ? e.value : _clip(Redactor.redact('${e.value}'), _maxMessage),
      };

  static String _randomId() {
    final random = Random.secure();
    return List.generate(8, (_) => random.nextInt(16).toRadixString(16)).join();
  }

  static String _clip(String s, int max) => s.length <= max ? s : s.substring(0, max);

  /// Dirige los eventos a [queue] sin pasar por Android ni enviarlos.
  @visibleForTesting
  static void debugUse(EventQueue? queue) {
    _lifecycle?.dispose();
    _lifecycle = null;
    _timer?.cancel();
    _queue = queue;
    _url = '';
    _enabled = true;
    _starting = false;
    _early.clear();
    _repeats.clear();
    _trail.clear();
    screen = 'inicio';
    _context = {'build': 'debug', 'version': 'test'};
  }
}

class Span {
  Span._(this.op);

  final String op;
  final Stopwatch _watch = Stopwatch()..start();
  bool _done = false;

  void end(bool ok, [Map<String, Object?> fields = const {}]) {
    if (_done) return;
    _done = true;
    Telemetry.perf('operation', _watch.elapsedMilliseconds, {...fields, 'op': op, 'ok': ok});
  }
}
