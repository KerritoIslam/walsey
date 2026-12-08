import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Argus dark-only theme.
///
/// Tokens:
///   background  #2A0D45
///   card        #3A1760
///   border      #5B2D8F
///   primary     #f2f2f3
///   secondary   #8ca4ac
///   accent      #B999FF
///   flagged     #F59E0B (amber — never red/green)
class ArgusTheme {
  static const Color background = Color(0xFF2A0D45);
  static const Color card = Color(0xFF3A1760);
  static const Color border = Color(0xFF5B2D8F);
  static const Color primary = Color(0xFFF2F2F3);
  static const Color secondary = Color(0xFF8CA4AC);
  static const Color accent = Color(0xFFB999FF);
  static const Color flagged = Color(0xFFF59E0B);
  static const Color surfaceVariant = Color(0xFF4A1E70);

  static BorderRadius get radius => BorderRadius.circular(18.0);
  static BorderRadius get smallRadius => BorderRadius.circular(10.0);

  ThemeData get theme => ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: background,
        cardColor: card,
        dividerColor: border,
        fontFamily: GoogleFonts.inter().fontFamily,

        textTheme: const TextTheme(
          displayLarge: TextStyle(
            color: primary,
            fontWeight: FontWeight.w700,
            fontSize: 28,
            letterSpacing: -0.5,
          ),
          headlineMedium: TextStyle(
            color: primary,
            fontWeight: FontWeight.w700,
            fontSize: 20,
            letterSpacing: -0.4,
          ),
          titleLarge: TextStyle(
            color: primary,
            fontWeight: FontWeight.w600,
            fontSize: 16,
          ),
          bodyLarge: TextStyle(color: primary, fontSize: 15, height: 1.5),
          bodyMedium: TextStyle(color: primary, fontSize: 14, height: 1.5),
          labelLarge: TextStyle(
            color: secondary,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),

        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: Color(0xFF1B0A2E),
            shadowColor: Colors.transparent,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: smallRadius),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            textStyle: const TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ),
        ),

        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: Color(0xFF1B0A2E),
            shadowColor: Colors.transparent,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: smallRadius),
          ),
        ),

        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: primary,
            side: const BorderSide(color: border, width: 1),
            shape: RoundedRectangleBorder(borderRadius: smallRadius),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          ),
        ),

        cardTheme: CardThemeData(
          color: card,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: const BorderSide(color: border, width: 1),
          ),
          margin: const EdgeInsets.all(8),
        ),

        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: surfaceVariant,
          border: OutlineInputBorder(
            borderRadius: smallRadius,
            borderSide: const BorderSide(color: border, width: 1),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: smallRadius,
            borderSide: const BorderSide(color: border, width: 1),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: smallRadius,
            borderSide: const BorderSide(color: accent, width: 1.5),
          ),
          hintStyle: const TextStyle(color: secondary),
          labelStyle: const TextStyle(color: secondary),
        ),

        checkboxTheme: CheckboxThemeData(
          checkColor: WidgetStateProperty.all(Color(0xFF1B0A2E)),
          fillColor: WidgetStateProperty.all(accent),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        ),

        switchTheme: SwitchThemeData(
          thumbColor: WidgetStateProperty.all(accent),
          trackColor: WidgetStateProperty.all(surfaceVariant),
        ),

        dividerTheme: const DividerThemeData(color: border, space: 1, thickness: 1),

        splashFactory: InkRipple.splashFactory,
        highlightColor: Colors.transparent,
        hoverColor: accent.withValues(alpha: 0.10),
      );

  static TextStyle spaceGrotesk({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
  }) {
    return GoogleFonts.spaceGrotesk(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
    );
  }

  static TextStyle inter({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
  }) {
    return GoogleFonts.inter(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
    );
  }
}
