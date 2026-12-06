import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';

/// Paleta "A · Ruido" (marca personal). Ver docs/concepto.md.
abstract final class Ruido {
  static const negro = Color(0xFF0B0B0B);
  static const fotocopia = Color(0xFFF1EDE4);
  static const sangre = Color(0xFFFF4A3D);
  static const toner = Color(0xFF8A8A86);
  static const superficie = Color(0xFF1A1A19);
  static const borde = Color(0xFF2A2A28);
}

// shortcut: google_fonts descarga las fuentes en el primer arranque; empaquetarlas en assets antes de publicar (uso sin red).
TextStyle anton({double size = 20, Color color = Ruido.fotocopia}) =>
    GoogleFonts.anton(fontSize: size, color: color, letterSpacing: 0.5);

TextStyle elite({double size = 13, Color color = Ruido.toner}) =>
    GoogleFonts.specialElite(fontSize: size, color: color);

TextStyle mono({double size = 14, Color color = Ruido.fotocopia}) =>
    GoogleFonts.jetBrainsMono(fontSize: size, color: color);

ThemeData chispaTheme() {
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: const ColorScheme.dark(
      surface: Ruido.negro,
      onSurface: Ruido.fotocopia,
      primary: Ruido.sangre,
      onPrimary: Ruido.negro,
      secondary: Ruido.fotocopia,
      onSecondary: Ruido.negro,
      outline: Ruido.borde,
    ),
    scaffoldBackgroundColor: Ruido.negro,
    dividerColor: Ruido.borde,
  );
  return base.copyWith(
    textTheme: GoogleFonts.interTextTheme(base.textTheme),
    appBarTheme: AppBarTheme(
      backgroundColor: Ruido.negro,
      foregroundColor: Ruido.fotocopia,
      elevation: 0,
      titleTextStyle: anton(size: 26),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: Ruido.sangre,
      foregroundColor: Ruido.negro,
    ),
  );
}
