import '../models/producto.dart';

/// Utilidades compartidas para todos los executors del ERP.
/// Centraliza lógica de normalización y conversión para evitar duplicación.
class ErpUtils {
  ErpUtils._();

  /// Normaliza un string: minúsculas + elimina tildes para búsqueda robusta.
  static String normalizar(dynamic v) {
    final s = v.toString().toLowerCase().trim();
    const acentos  = 'áéíóúàèìòùäëïöüâêîôûãõñ';
    const normales = 'aeiouaeiouaeiouaeiouaeiouaon';
    final buf = StringBuffer();
    for (final c in s.runes) {
      final ch = String.fromCharCode(c);
      final idx = acentos.indexOf(ch);
      buf.write(idx >= 0 ? normales[idx] : ch);
    }
    return buf.toString();
  }

  /// Busca un producto por nombre con normalización de tildes y búsqueda parcial.
  static Producto? buscarProducto(String nombre, List<Producto> lista) {
    final norm = normalizar(nombre);
    if (norm.isEmpty) return null;
    for (final p in lista) {
      if (normalizar(p.nombre) == norm) return p;
    }
    for (final p in lista) {
      final n = normalizar(p.nombre);
      if (n.contains(norm) || norm.contains(n)) return p;
    }
    return null;
  }

  /// Convierte de forma segura cualquier valor a int.
  static int toInt(dynamic v, [int fallback = 0]) {
    if (v == null) return fallback;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString()) ?? fallback;
  }

  /// Convierte de forma segura cualquier valor a double.
  static double toDouble(dynamic v, [double fallback = 0.0]) {
    if (v == null) return fallback;
    if (v is double) return v;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? fallback;
  }

  /// Limpia mensajes de excepción para mostrarlos al usuario.
  static String limpiarError(String e) =>
      e.replaceFirst('Exception: ', '').replaceFirst('FormatException: ', '');
}
