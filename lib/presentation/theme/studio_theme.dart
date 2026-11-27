import 'package:flutter/material.dart';

abstract final class StudioColors {
  static const Color canvas = Color(0xFF0D1016);
  static const Color surface = Color(0xFF151923);
  static const Color card = Color(0xFF1C2230);
  static const Color cardElevated = Color(0xFF232A3B);
  static const Color border = Color(0xFF2B3448);

  static const Color accent = Color(0xFFF5B700); // Nikon-inspired amber
  static const Color telemetry = Color(0xFF38BDF8);
  static const Color success = Color(0xFF22C55E);
  static const Color warning = Color(0xFFF59E0B);
  static const Color danger = Color(0xFFEF4444);

  static const Color textPrimary = Color(0xFFF1F5F9);
  static const Color textSecondary = Color(0xFF94A3B8);
  static const Color textMuted = Color(0xFF64748B);
}

abstract final class StudioTheme {
  static ThemeData dark() {
    const colorScheme = ColorScheme.dark(
      primary: StudioColors.accent,
      onPrimary: Color(0xFF111318),
      secondary: StudioColors.telemetry,
      onSecondary: Color(0xFF0B1117),
      surface: StudioColors.surface,
      onSurface: StudioColors.textPrimary,
      error: StudioColors.danger,
      outline: StudioColors.border,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: StudioColors.canvas,
      cardTheme: CardThemeData(
        color: StudioColors.card,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: StudioColors.border, width: 1),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: StudioColors.border,
        thickness: 1,
        space: 1,
      ),
      navigationRailTheme: const NavigationRailThemeData(
        backgroundColor: StudioColors.surface,
        selectedIconTheme: IconThemeData(color: StudioColors.accent),
        unselectedIconTheme: IconThemeData(color: StudioColors.textSecondary),
        selectedLabelTextStyle: TextStyle(
          color: StudioColors.accent,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelTextStyle: TextStyle(
          color: StudioColors.textSecondary,
          fontSize: 12,
        ),
        indicatorColor: Color(0x26F5B700),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: StudioColors.surface,
        indicatorColor: const Color(0x26F5B700),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? StudioColors.accent : StudioColors.textSecondary,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 22,
            color: selected ? StudioColors.accent : StudioColors.textSecondary,
          );
        }),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: StudioColors.card,
        selectedColor: const Color(0x33F5B700),
        side: const BorderSide(color: StudioColors.border),
        labelStyle: const TextStyle(fontSize: 12, color: StudioColors.textPrimary),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: StudioColors.cardElevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: StudioColors.border),
        ),
        textStyle: const TextStyle(color: StudioColors.textPrimary, fontSize: 12),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: StudioColors.accent,
          foregroundColor: const Color(0xFF111318),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: StudioColors.textPrimary,
          side: const BorderSide(color: StudioColors.border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: StudioColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: StudioColors.border),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: StudioColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
      ),
    );
  }
}

String formatByteSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
