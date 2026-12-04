/// Mensaje para el modo rápido cuando el pack aún no llega a 3 stickers (null si no hay nada que avisar).
String? avisoPackIncompleto(int total) {
  if (total <= 0 || total >= 3) return null;
  final faltan = 3 - total;
  return "Sticker añadido ($total de 3). Añade $faltan más para poder enviarlo a WhatsApp";
}
