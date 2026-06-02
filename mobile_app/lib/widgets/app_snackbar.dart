import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Snackbars unificados con estilo dark, borde coloreado e ícono semántico.
/// Uso: AppSnackbar.exito(context, 'Guardado');
class AppSnackbar {
  static void exito(BuildContext context, String mensaje) => _show(
        context, mensaje,
        bg: const Color(0xFF1A3A2A),
        accent: const Color(0xFF2ECC71),
        icon: Icons.check_circle_rounded,
      );

  static void error(BuildContext context, String mensaje) => _show(
        context, mensaje,
        bg: const Color(0xFF3A1A1A),
        accent: const Color(0xFFE74C3C),
        icon: Icons.error_rounded,
      );

  static void info(BuildContext context, String mensaje) => _show(
        context, mensaje,
        bg: const Color(0xFF1A1A3A),
        accent: const Color(0xFF3498DB),
        icon: Icons.info_rounded,
      );

  static void aviso(BuildContext context, String mensaje) => _show(
        context, mensaje,
        bg: const Color(0xFF2A1800),
        accent: const Color(0xFFE67E22),
        icon: Icons.warning_amber_rounded,
      );

  static void _show(
    BuildContext context,
    String mensaje, {
    required Color bg,
    required Color accent,
    required IconData icon,
  }) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: bg,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: accent.withValues(alpha: 0.45), width: 1.2),
          ),
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          content: Row(children: [
            Icon(icon, color: accent, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                mensaje,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                ),
              ),
            ),
          ]),
          duration: const Duration(seconds: 3),
        ),
      );
  }
}
