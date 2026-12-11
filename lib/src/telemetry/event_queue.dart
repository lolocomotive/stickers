import 'dart:convert';
import 'dart:io';

/// Cola persistente: un evento JSON por línea. Se descartan los más antiguos al superar el límite.
///
/// Las operaciones son síncronas a propósito: no se pisan entre sí y un error fatal queda
/// escrito antes de que muera el proceso.
class EventQueue {
  EventQueue(this.file, {this.maxEvents = 1000});

  final File file;
  final int maxEvents;
  int _size = -1;

  void add(String line) {
    if (_size < 0) _size = _readAll().length;
    file.writeAsStringSync('$line\n', mode: FileMode.append);
    if (++_size > maxEvents) {
      final all = _readAll();
      // Margen del 10 % para no reescribir el fichero en cada evento
      final keep = maxEvents * 9 ~/ 10;
      _write(all.sublist(all.length > keep ? all.length - keep : 0));
    }
  }

  /// Los más antiguos, sin superar [max] eventos ni (aprox.) [maxChars].
  List<String> peek(int max, int maxChars) {
    final out = <String>[];
    var chars = 0;
    for (final line in _readAll()) {
      chars += line.length;
      if (out.length >= max || (out.isNotEmpty && chars > maxChars)) break;
      out.add(line);
    }
    return out;
  }

  /// Quita las líneas ya enviadas (aunque entretanto se haya recortado la cola).
  void remove(List<String> sent) {
    final all = _readAll();
    for (final line in sent) {
      all.remove(line);
    }
    _write(all);
  }

  void clear() {
    if (file.existsSync()) file.deleteSync();
    _size = 0;
  }

  List<String> _readAll() {
    if (!file.existsSync()) return [];
    // allowMalformed tolera bytes cortados por un cierre brusco
    return utf8.decode(file.readAsBytesSync(), allowMalformed: true).split('\n').where((l) => l.isNotEmpty).toList();
  }

  void _write(List<String> lines) {
    final tmp = File('${file.path}.tmp');
    tmp.writeAsStringSync(lines.map((l) => '$l\n').join(), flush: true);
    tmp.renameSync(file.path);
    _size = lines.length;
  }
}
