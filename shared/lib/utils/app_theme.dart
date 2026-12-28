import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class AppTheme {
  // Light Mode Colors
  static const Color lightPrimary = Color(0xFF4CAF50);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightBackground = Color(0xFFF8F9FA);
  static const Color lightText = Color(0xFF000000);
  static const Color lightTextSecondary = Color(0xFF666666);
  static const Color lightHint = Color(0xFF9E9E9E);

  // Dark Mode Colors
  static const Color darkPrimary = Color(0xFF66BB6A);
  static const Color darkSurface = Color(0xFF2C2C2C);
  static const Color darkBackground = Color(0xFF121212);
  static const Color darkText = Color(0xFFFFFFFF);
  static const Color darkTextSecondary = Color(0xFFA0A0A0);
  static const Color darkHint = Color(0xFF757575);

  // ── Backward-compatible static constants for existing screens ──
  static const Color primaryColor = Color(0xFFFF6B35);
  static const Color primaryDark = Color(0xFFE55A2B);
  static const Color primaryLight = Color(0xFFFF8F66);
  static const Color secondaryColor = Color(0xFF2E7D32);
  static const Color accentColor = Color(0xFF1976D2);
  static const Color successColor = Color(0xFF4CAF50);
  static const Color warningColor = Color(0xFFFF9800);
  static const Color errorColor = Color(0xFFF44336);
  static const Color backgroundColor = Color(0xFFF8F9FA);
  static const Color surfaceColor = Color(0xFFFFFFFF);
  static const Color textPrimary = Color(0xFF000000);
  static const Color textSecondary = Color(0xFF666666);

  static ThemeData get lightTheme {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: const ColorScheme.light(
        primary: lightPrimary,
        surface: lightSurface,
        background: lightBackground,
        onPrimary: Colors.white,
        onSurface: lightText,
        onBackground: lightText,
      ),
      scaffoldBackgroundColor: lightBackground,
      textTheme: const TextTheme(
        displayLarge: TextStyle(
            color: Color(0xFF000000),
            fontSize: 32,
            fontWeight: FontWeight.bold),
        displayMedium: TextStyle(
            color: Color(0xFF000000),
            fontSize: 28,
            fontWeight: FontWeight.bold),
        displaySmall: TextStyle(
            color: Color(0xFF000000),
            fontSize: 24,
            fontWeight: FontWeight.bold),
        headlineLarge: TextStyle(
            color: Color(0xFF000000),
            fontSize: 28,
            fontWeight: FontWeight.w600),
        headlineMedium: TextStyle(
            color: Color(0xFF000000),
            fontSize: 24,
            fontWeight: FontWeight.w600),
        headlineSmall: TextStyle(
            color: Color(0xFF000000),
            fontSize: 20,
            fontWeight: FontWeight.w600),
        titleLarge: TextStyle(
            color: Color(0xFF000000),
            fontSize: 18,
            fontWeight: FontWeight.w600),
        titleMedium: TextStyle(
            color: Color(0xFF000000),
            fontSize: 16,
            fontWeight: FontWeight.w500),
        titleSmall: TextStyle(
            color: Color(0xFF000000),
            fontSize: 14,
            fontWeight: FontWeight.w500),
        bodyLarge: TextStyle(color: Color(0xFF000000), fontSize: 16),
        bodyMedium: TextStyle(color: Color(0xFF000000), fontSize: 14),
        bodySmall: TextStyle(color: Color(0xFF666666), fontSize: 12),
        labelLarge: TextStyle(
            color: Color(0xFF000000),
            fontSize: 14,
            fontWeight: FontWeight.w500),
        labelMedium: TextStyle(color: Color(0xFF000000), fontSize: 12),
        labelSmall: TextStyle(color: Color(0xFF666666), fontSize: 10),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFFFFFFFF),
        foregroundColor: Color(0xFF000000),
        elevation: 0,
        centerTitle: true,
        titleTextStyle: TextStyle(
            color: Color(0xFF000000),
            fontSize: 20,
            fontWeight: FontWeight.bold),
        systemOverlayStyle: SystemUiOverlayStyle.dark,
      ),
      inputDecorationTheme: InputDecorationTheme(
        labelStyle: const TextStyle(color: Color(0xFF333333)),
        hintStyle: const TextStyle(color: lightHint),
        floatingLabelStyle: const TextStyle(color: lightPrimary),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFFE0E0E0)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFFE0E0E0)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: lightPrimary, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFFF44336)),
        ),
        fillColor: const Color(0xFFFFFFFF),
        filled: true,
      ),
      tabBarTheme: const TabBarThemeData(
        labelColor: Color(0xFF000000),
        unselectedLabelColor: Color(0xFF666666),
        indicatorColor: Color(0xFF4CAF50),
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: Color(0xFFFFFFFF),
        selectedItemColor: Color(0xFF4CAF50),
        unselectedItemColor: Color(0xFF9E9E9E),
        selectedLabelStyle: TextStyle(
            color: Color(0xFF4CAF50),
            fontSize: 12,
            fontWeight: FontWeight.w600),
        unselectedLabelStyle: TextStyle(color: Color(0xFF9E9E9E), fontSize: 12),
        type: BottomNavigationBarType.fixed,
        elevation: 8,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: const Color(0xFFFFFFFF),
        selectedIconTheme: const IconThemeData(color: Color(0xFF4CAF50)),
        unselectedIconTheme: const IconThemeData(color: Color(0xFF757575)),
        selectedLabelTextStyle: const TextStyle(
            color: Color(0xFF4CAF50),
            fontSize: 12,
            fontWeight: FontWeight.w600),
        unselectedLabelTextStyle:
            const TextStyle(color: Color(0xFF757575), fontSize: 12),
        indicatorColor: const Color(0xFF4CAF50).withAlpha(25),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          foregroundColor: Colors.white,
          backgroundColor: lightPrimary,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: lightPrimary),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(foregroundColor: lightPrimary),
      ),
      cardTheme: const CardThemeData(
        color: Color(0xFFFFFFFF),
        surfaceTintColor: Color(0xFFFFFFFF),
      ),
      listTileTheme: const ListTileThemeData(
        titleTextStyle: TextStyle(color: Color(0xFF000000), fontSize: 16),
        subtitleTextStyle: TextStyle(color: Color(0xFF666666), fontSize: 14),
      ),
      chipTheme: const ChipThemeData(
        labelStyle: TextStyle(color: Color(0xFF000000), fontSize: 12),
        backgroundColor: Color(0xFFF0F0F0),
        secondaryLabelStyle: TextStyle(color: Colors.white),
      ),
      dividerTheme: const DividerThemeData(
        color: Color(0xFFEEEEEE),
        thickness: 1,
        space: 1,
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: Color(0xFFFFFFFF),
        titleTextStyle: TextStyle(
            color: Color(0xFF000000),
            fontSize: 20,
            fontWeight: FontWeight.bold),
        contentTextStyle: TextStyle(color: Color(0xFF000000), fontSize: 14),
      ),
    );
  }

  static ThemeData get darkTheme {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: const ColorScheme.dark(
        primary: darkPrimary,
        surface: darkSurface,
        background: darkBackground,
        onPrimary: Colors.white,
        onSurface: darkText,
        onBackground: darkText,
      ),
      scaffoldBackgroundColor: darkBackground,
      textTheme: const TextTheme(
        displayLarge: TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 32,
            fontWeight: FontWeight.bold),
        displayMedium: TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 28,
            fontWeight: FontWeight.bold),
        displaySmall: TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 24,
            fontWeight: FontWeight.bold),
        headlineLarge: TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 28,
            fontWeight: FontWeight.w600),
        headlineMedium: TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 24,
            fontWeight: FontWeight.w600),
        headlineSmall: TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 20,
            fontWeight: FontWeight.w600),
        titleLarge: TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 18,
            fontWeight: FontWeight.w600),
        titleMedium: TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 16,
            fontWeight: FontWeight.w500),
        titleSmall: TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 14,
            fontWeight: FontWeight.w500),
        bodyLarge: TextStyle(color: Color(0xFFFFFFFF), fontSize: 16),
        bodyMedium: TextStyle(color: Color(0xFFFFFFFF), fontSize: 14),
        bodySmall: TextStyle(color: Color(0xFFA0A0A0), fontSize: 12),
        labelLarge: TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 14,
            fontWeight: FontWeight.w500),
        labelMedium: TextStyle(color: Color(0xFFFFFFFF), fontSize: 12),
        labelSmall: TextStyle(color: Color(0xFFA0A0A0), fontSize: 10),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFF1E1E1E),
        foregroundColor: Color(0xFFFFFFFF),
        elevation: 1,
        centerTitle: true,
        titleTextStyle: TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 20,
            fontWeight: FontWeight.bold),
        systemOverlayStyle: SystemUiOverlayStyle.light,
      ),
      inputDecorationTheme: InputDecorationTheme(
        labelStyle: const TextStyle(color: Color(0xFFE0E0E0)),
        hintStyle: const TextStyle(color: darkHint),
        floatingLabelStyle: const TextStyle(color: darkPrimary),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFF4A4A4A)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFF4A4A4A)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: darkPrimary, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFFF44336)),
        ),
        fillColor: const Color(0xFF3A3A3A),
        filled: true,
      ),
      tabBarTheme: const TabBarThemeData(
        labelColor: Color(0xFFFFFFFF),
        unselectedLabelColor: Color(0xFFA0A0A0),
        indicatorColor: Color(0xFF66BB6A),
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: Color(0xFF1E1E1E),
        selectedItemColor: Color(0xFF66BB6A),
        unselectedItemColor: Color(0xFF757575),
        selectedLabelStyle: TextStyle(
            color: Color(0xFF66BB6A),
            fontSize: 12,
            fontWeight: FontWeight.w600),
        unselectedLabelStyle: TextStyle(color: Color(0xFF757575), fontSize: 12),
        type: BottomNavigationBarType.fixed,
        elevation: 8,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: const Color(0xFF1E1E1E),
        selectedIconTheme: const IconThemeData(color: Color(0xFF66BB6A)),
        unselectedIconTheme: const IconThemeData(color: Color(0xFFA0A0A0)),
        selectedLabelTextStyle: const TextStyle(
            color: Color(0xFF66BB6A),
            fontSize: 12,
            fontWeight: FontWeight.w600),
        unselectedLabelTextStyle:
            const TextStyle(color: Color(0xFFA0A0A0), fontSize: 12),
        indicatorColor: const Color(0xFF66BB6A).withAlpha(77),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          foregroundColor: Colors.white,
          backgroundColor: darkPrimary,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: darkPrimary),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(foregroundColor: darkPrimary),
      ),
      cardTheme: const CardThemeData(
        color: Color(0xFF2C2C2C),
        surfaceTintColor: Color(0xFF2C2C2C),
      ),
      listTileTheme: const ListTileThemeData(
        titleTextStyle: TextStyle(color: Color(0xFFFFFFFF), fontSize: 16),
        subtitleTextStyle: TextStyle(color: Color(0xFFA0A0A0), fontSize: 14),
      ),
      chipTheme: const ChipThemeData(
        labelStyle: TextStyle(color: Color(0xFFE0E0E0), fontSize: 12),
        backgroundColor: Color(0xFF3A3A3A),
        secondaryLabelStyle: TextStyle(color: Colors.white),
      ),
      dividerTheme: const DividerThemeData(
        color: Color(0xFF3A3A3A),
        thickness: 1,
        space: 1,
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: Color(0xFF2C2C2C),
        titleTextStyle: TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 20,
            fontWeight: FontWeight.bold),
        contentTextStyle: TextStyle(color: Color(0xFFFFFFFF), fontSize: 14),
      ),
    );
  }
}
