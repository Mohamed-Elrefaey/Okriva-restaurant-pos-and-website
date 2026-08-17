import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class CustomerColors {
  CustomerColors._();

  // Warm charcoal rather than flat black keeps food photos and orange-red
  // actions vivid while preserving a premium, late-night restaurant mood.
  static const Color bg = Color(0xFF12100F);
  static const Color surfaceContainerLowest = Color(0xFF0D0C0B);
  static const Color surfaceContainerLow = Color(0xFF191513);
  static const Color surfaceContainer = Color(0xFF211C19);
  static const Color surfaceContainerHigh = Color(0xFF2B2522);
  static const Color surfaceContainerHighest = Color(0xFF39312D);
  static const Color onSurface = Color(0xFFFFF8F3);
  static const Color onSurfaceVariant = Color(0xFFE7C9BE);

  static const Color primary = Color(0xFFE34B35);
  static const Color onPrimary = Color(0xFFFFFFFF);
  static const Color primaryContainer = Color(0xFFE34B35);
  static const Color onPrimaryContainer = Color(0xFFFFF2F0);

  static const Color tertiary = Color(0xFFFFC857);
  static const Color onTertiary = Color(0xFF1C1B1B);
  static const Color tertiaryContainer = Color(0xFFE9C349);
  static const Color onTertiaryContainer = Color(0xFF1C1B1B);

  static const Color secondary = Color(0xFF8BDB91);
  static const Color onSecondary = Color(0xFF1C1B1B);

  static const Color error = Color(0xFFE53935);

  static const Color outline = Color(0xFFC9A79A);
  static const Color outlineVariant = Color(0xFF5B4640);

  static const Color shimmerBase = Color(0xFF2A2A2A);
  static const Color shimmerHighlight = Color(0xFF353534);
}

class CustomerFonts {
  CustomerFonts._();

  static const double displayLg = 48;
  static const double displayMd = 36;
  static const double displaySm = 30;
  static const double headlineLg = 32;
  static const double headlineMd = 28;
  static const double headlineSm = 24;
  static const double titleLg = 22;
  static const double titleMd = 20;
  static const double titleSm = 18;
  static const double bodyLg = 16;
  static const double bodyMd = 14;
  static const double bodySm = 12;
  static const double labelLg = 14;
  static const double labelMd = 12;
  static const double labelSm = 11;

  static String get bodyFont => 'Cairo';
  static String get displayFont => 'Cairo';
}

class CustomerSpacing {
  CustomerSpacing._();

  static const double marginDesktop = 64;
  static const double marginMobile = 16;
  static const double containerMax = 1280;
  static const double gutter = 24;

  static const double radiusSm = 6;
  static const double radiusMd = 10;
  static const double radiusLg = 18;
  static const double radiusXl = 24;
}

TextStyle _beVietnamPro(double size, FontWeight weight, Color color,
    {double? height}) {
  return GoogleFonts.getFont(
    CustomerFonts.displayFont,
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: height,
  );
}

TextStyle _plusJakartaSans(double size, FontWeight weight, Color color,
    {double? height}) {
  return GoogleFonts.getFont(
    CustomerFonts.bodyFont,
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: height,
  );
}

class CustomerTheme {
  static ThemeData getDarkTheme() {
    const colorScheme = ColorScheme.dark(
      primary: CustomerColors.primary,
      onPrimary: CustomerColors.onPrimary,
      primaryContainer: CustomerColors.primaryContainer,
      onPrimaryContainer: CustomerColors.onPrimaryContainer,
      secondary: CustomerColors.secondary,
      onSecondary: CustomerColors.onSecondary,
      tertiary: CustomerColors.tertiary,
      onTertiary: CustomerColors.onTertiary,
      tertiaryContainer: CustomerColors.tertiaryContainer,
      onTertiaryContainer: CustomerColors.onTertiaryContainer,
      error: CustomerColors.error,
      surface: CustomerColors.surfaceContainerLow,
      onSurface: CustomerColors.onSurface,
      onSurfaceVariant: CustomerColors.onSurfaceVariant,
      outline: CustomerColors.outline,
      outlineVariant: CustomerColors.outlineVariant,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: CustomerColors.bg,
      fontFamily: CustomerFonts.bodyFont,
      textTheme: TextTheme(
        displayLarge: _beVietnamPro(
            CustomerFonts.displayLg, FontWeight.w700, CustomerColors.onSurface),
        displayMedium: _beVietnamPro(
            CustomerFonts.displayMd, FontWeight.w700, CustomerColors.onSurface),
        displaySmall: _beVietnamPro(
            CustomerFonts.displaySm, FontWeight.w600, CustomerColors.onSurface),
        headlineLarge: _beVietnamPro(CustomerFonts.headlineLg, FontWeight.w700,
            CustomerColors.onSurface),
        headlineMedium: _beVietnamPro(CustomerFonts.headlineMd, FontWeight.w600,
            CustomerColors.onSurface),
        headlineSmall: _beVietnamPro(CustomerFonts.headlineSm, FontWeight.w600,
            CustomerColors.onSurface),
        titleLarge: _plusJakartaSans(
            CustomerFonts.titleLg, FontWeight.w700, CustomerColors.onSurface),
        titleMedium: _plusJakartaSans(
            CustomerFonts.titleMd, FontWeight.w600, CustomerColors.onSurface),
        titleSmall: _plusJakartaSans(
            CustomerFonts.titleSm, FontWeight.w600, CustomerColors.onSurface),
        bodyLarge: _plusJakartaSans(
            CustomerFonts.bodyLg, FontWeight.w400, CustomerColors.onSurface),
        bodyMedium: _plusJakartaSans(
            CustomerFonts.bodyMd, FontWeight.w400, CustomerColors.onSurface),
        bodySmall: _plusJakartaSans(CustomerFonts.bodySm, FontWeight.w400,
            CustomerColors.onSurfaceVariant),
        labelLarge: _plusJakartaSans(
            CustomerFonts.labelLg, FontWeight.w600, CustomerColors.onSurface),
        labelMedium: _plusJakartaSans(CustomerFonts.labelMd, FontWeight.w500,
            CustomerColors.onSurfaceVariant),
        labelSmall: _plusJakartaSans(CustomerFonts.labelSm, FontWeight.w500,
            CustomerColors.onSurfaceVariant),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: CustomerColors.surfaceContainerLow,
        foregroundColor: CustomerColors.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        titleTextStyle: _plusJakartaSans(
            CustomerFonts.titleMd, FontWeight.w700, CustomerColors.onSurface),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: CustomerColors.surfaceContainerLow,
        selectedItemColor: CustomerColors.primary,
        unselectedItemColor: CustomerColors.onSurfaceVariant.withAlpha(120),
        type: BottomNavigationBarType.fixed,
        elevation: 0,
        selectedLabelStyle: _plusJakartaSans(
            CustomerFonts.labelSm, FontWeight.w600, CustomerColors.primary),
        unselectedLabelStyle: _plusJakartaSans(CustomerFonts.labelSm,
            FontWeight.w500, CustomerColors.onSurfaceVariant),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd)),
        color: CustomerColors.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        clipBehavior: Clip.antiAlias,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: CustomerColors.surfaceContainerHigh,
        hintStyle: _plusJakartaSans(CustomerFonts.bodyMd, FontWeight.w400,
            CustomerColors.onSurfaceVariant.withAlpha(140)),
        labelStyle: _plusJakartaSans(CustomerFonts.bodyMd, FontWeight.w400,
            CustomerColors.onSurfaceVariant),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
          borderSide: BorderSide(color: CustomerColors.outline.withAlpha(80)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
          borderSide: BorderSide(color: CustomerColors.outline.withAlpha(80)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
          borderSide:
              const BorderSide(color: CustomerColors.primary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
          borderSide: const BorderSide(color: CustomerColors.error),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: CustomerColors.primary,
          foregroundColor: CustomerColors.onPrimary,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm)),
          textStyle: _plusJakartaSans(
              CustomerFonts.labelLg, FontWeight.w600, CustomerColors.onPrimary),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: CustomerColors.primary,
          foregroundColor: CustomerColors.onPrimary,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm)),
          textStyle: _plusJakartaSans(
              CustomerFonts.labelLg, FontWeight.w600, CustomerColors.onPrimary),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: CustomerColors.primary,
          side: const BorderSide(color: CustomerColors.primary),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm)),
          textStyle: _plusJakartaSans(
              CustomerFonts.labelLg, FontWeight.w600, CustomerColors.primary),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: CustomerColors.primary,
        foregroundColor: CustomerColors.onPrimary,
        elevation: 0,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd)),
      ),
      dividerTheme: DividerThemeData(
        color: CustomerColors.outlineVariant.withAlpha(80),
        thickness: 1,
        space: 1,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: CustomerColors.surfaceContainerHigh,
        selectedColor: CustomerColors.primary,
        labelStyle: _plusJakartaSans(
            CustomerFonts.labelSm, FontWeight.w500, CustomerColors.onSurface),
        secondaryLabelStyle: _plusJakartaSans(
            CustomerFonts.labelSm, FontWeight.w500, CustomerColors.onPrimary),
        side: BorderSide.none,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CustomerSpacing.radiusXl)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: CustomerColors.surfaceContainerHigh,
        contentTextStyle: _plusJakartaSans(
            CustomerFonts.bodyMd, FontWeight.w500, CustomerColors.onSurface),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: CustomerColors.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
              top: Radius.circular(CustomerSpacing.radiusLg)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: CustomerColors.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: CustomerColors.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd)),
      ),
      dropdownMenuTheme: DropdownMenuThemeData(
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: CustomerColors.surfaceContainerHigh,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
            borderSide: BorderSide(color: CustomerColors.outline.withAlpha(80)),
          ),
        ),
      ),
    );
  }
}
