import 'dart:convert';

/// Cuerpo de POST /loki/api/v1/push. Etiquetas de baja cardinalidad (app, kind, level, build,
/// version); el detalle va en la línea JSON y se filtra en Grafana con `| json`.
class LokiPayload {
  LokiPayload._();

  static const app = 'stickers';
  static const _labels = ['kind', 'level', 'build', 'version'];

  /// Acepta la base ("https://loki.ejemplo.com") o la URL completa de push.
  static String pushUrl(String base) {
    var trimmed = base.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed.endsWith('/loki/api/v1/push') ? trimmed : '$trimmed/loki/api/v1/push';
  }

  /// Cada elemento de [events] es una línea JSON de la cola (con "ts" en ms y las etiquetas).
  static String build(List<String> events) {
    final streams = <String, Map<String, Object>>{};
    var sequence = 0;
    for (final raw in events) {
      final Map<String, dynamic> event;
      final int ts;
      try {
        event = jsonDecode(raw) as Map<String, dynamic>;
        ts = event.remove('ts') as int;
      } catch (_) {
        continue; // línea corrupta (p. ej. escritura cortada): se descarta
      }
      final labels = <String, String>{
        'app': app,
        for (final label in _labels) label: '${event.remove(label) ?? 'unknown'}',
      };
      final stream = streams.putIfAbsent(jsonEncode(labels), () => {'stream': labels, 'values': <List<String>>[]});
      // Nanosegundos; el contador desempata eventos del mismo milisegundo
      (stream['values'] as List<List<String>>).add(['${ts * 1000000 + (sequence++ % 1000000)}', jsonEncode(event)]);
    }
    return jsonEncode({'streams': streams.values.toList()});
  }
}
