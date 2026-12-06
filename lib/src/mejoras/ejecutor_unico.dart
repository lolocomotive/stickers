/// Ejecuta una tarea asíncrona a la vez: mientras hay una en marcha, ignora las nuevas.
class EjecutorUnico {
  bool ocupado = false;

  /// Devuelve false (sin ejecutar) si ya hay una tarea en marcha. Libera el estado aunque falle.
  Future<bool> ejecutar(Future<void> Function() tarea) async {
    if (ocupado) return false;
    ocupado = true;
    try {
      await tarea();
      return true;
    } finally {
      ocupado = false;
    }
  }
}
