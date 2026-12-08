/// Lógica pura para añadir varios stickers seguidos (flag anadir_varios_stickers).
int plazasLibres(int actuales, {int max = 30}) => actuales >= max ? 0 : max - actuales;

({List<String> aceptados, int omitidos}) recortarSeleccion(List<String> rutas, int plazas) {
  final n = plazas < 0 ? 0 : plazas;
  if (rutas.length <= n) return (aceptados: List.of(rutas), omitidos: 0);
  return (aceptados: rutas.sublist(0, n), omitidos: rutas.length - n);
}

class ResultadoLote {
  const ResultadoLote(this.anadidos, this.saltados, this.parado);
  final int anadidos;
  final int saltados;
  final bool parado;
}

/// Procesa [rutas] en orden. Para si no quedan plazas; si [anadir] falla y quedan más, pregunta.
Future<ResultadoLote> procesarLote({
  required List<String> rutas,
  required int Function() plazas,
  required Future<bool> Function(String ruta) anadir,
  required Future<bool> Function(int restantes) continuarTrasFallo,
}) async {
  var ok = 0, saltados = 0;
  for (var i = 0; i < rutas.length; i++) {
    if (plazas() <= 0) break;
    if (await anadir(rutas[i])) {
      ok++;
    } else {
      saltados++;
      final restantes = rutas.length - i - 1;
      if (restantes > 0 && !await continuarTrasFallo(restantes)) {
        return ResultadoLote(ok, saltados, true);
      }
    }
  }
  return ResultadoLote(ok, saltados, false);
}
