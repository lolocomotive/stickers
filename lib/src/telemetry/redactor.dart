/// Elimina secretos e identificadores antes de guardar o enviar nada.
class Redactor {
  Redactor._();

  static final _email = RegExp(r'[\w.+-]+@[\w-]+\.[\w.-]+');
  static final _bearer = RegExp(r'bearer\s+[\w.~+/=-]+', caseSensitive: false);
  static final _param = RegExp(r'\b(api_?key|key|token|password|secret|uid|user_?id)(\s*[=:]\s*)[^\s,&;)]+',
      caseSensitive: false);

  /// Cadenas largas con letras y cifras: UUID, claves. Los nombres de fichero y de clase no lo son.
  static final _longId = RegExp(r'\b(?=[A-Za-z0-9-]*\d)(?=[A-Za-z0-9-]*[A-Za-z])[A-Za-z0-9-]{20,}\b');

  static String redact(String? text) {
    if (text == null) return '';
    return text
        .replaceAll(_email, '<email>')
        .replaceAll(_bearer, 'Bearer <redacted>')
        .replaceAllMapped(_param, (m) => '${m[1]}${m[2]}<redacted>')
        .replaceAll(_longId, '<id>');
  }
}
