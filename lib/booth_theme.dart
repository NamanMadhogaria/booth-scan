// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

abstract final class BoothTheme {
  static const canvas = Color(0xff05050a);
  static const surface = Color(0xff131319);
  static const field = Color(0xff1a1c29);
  static const raised = Color(0xff1f1f26);
  static const ink = Color(0xfff9f7fa);
  static const muted = Color(0xffbcbbc6);
  static const line = Color(0xff35343f);
  static const rose = Color(0xfff53d6b);
  static const accent = Color(0xffff4f72);
  static const softRose = Color(0xffffb2ba);
  static const onRose = Color(0xff11080e);
  static const violet = Color(0xff581f79);
  static const roseGradientEnd = Color(0xfff33b64);
  static const medium = [FontVariation('wght', 500)];

  static ThemeData build() {
    final scheme = ColorScheme.fromSeed(
      seedColor: rose,
      brightness: Brightness.dark,
      primary: rose,
      onPrimary: onRose,
      primaryContainer: const Color(0xff371622),
      onPrimaryContainer: softRose,
      surface: canvas,
      surfaceContainer: surface,
      surfaceContainerHigh: raised,
      surfaceContainerHighest: field,
      onSurface: ink,
      onSurfaceVariant: muted,
      outline: const Color(0xff777583),
      outlineVariant: line,
    );
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: line),
    );
    const buttonLabel = TextStyle(
      fontFamily: 'Outfit',
      fontSize: 16,
      fontVariations: medium,
    );
    return ThemeData(
      colorScheme: scheme,
      fontFamily: 'Outfit',
      appBarTheme: const AppBarTheme(
        backgroundColor: surface,
        foregroundColor: ink,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: TextStyle(
          fontFamily: 'Outfit',
          fontSize: 22,
          fontVariations: medium,
          color: ink,
        ),
      ),
      cardTheme: CardThemeData(
        color: surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: line),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        modalBackgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: muted,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: field,
        border: fieldBorder,
        enabledBorder: fieldBorder,
        focusedBorder: fieldBorder.copyWith(
          borderSide: const BorderSide(color: accent, width: 1.5),
        ),
        helperStyle: const TextStyle(color: softRose),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 54),
          textStyle: buttonLabel,
          shape: const StadiumBorder(),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 48),
          foregroundColor: softRose,
          side: const BorderSide(color: line),
          shape: const StadiumBorder(),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: softRose),
      ),
    );
  }
}
