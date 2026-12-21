import 'package:flutter/material.dart';

/// Original QR menu identity. Fonts and logo are bundled for offline use.
abstract final class NohutBrand {
  static const green = Color(0xff123B2D);
  static const gold = Color(0xffC7A15D);
  static const cream = Color(0xffF7F5EE);
  static const card = Color(0xffFFFFFF);
  static const ink = Color(0xff18372C);
  static const muted = Color(0xff65736C);
  static const bodyFont = 'Segoe UI';
  static const headingFont = 'Bree Serif';

  static ThemeData theme() {
    final base = ThemeData(
      useMaterial3: true,
      fontFamily: bodyFont,
      colorScheme: ColorScheme.fromSeed(seedColor: green).copyWith(
        primary: green,
        onPrimary: Colors.white,
        secondary: gold,
        surface: card,
        onSurface: ink,
        primaryContainer: const Color(0xffE8F0E9),
        onPrimaryContainer: green,
        outline: const Color(0xffBECFC5),
      ),
      scaffoldBackgroundColor: cream,
    );
    return base.copyWith(
      hoverColor: const Color(0x10123B2D),
      focusColor: const Color(0x24175C42),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating, backgroundColor: green,
        contentTextStyle: TextStyle(color: Colors.white, fontSize: 14),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 350),
        decoration: BoxDecoration(color: green, borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(color: Colors.white, fontSize: 13),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: card, surfaceTintColor: Colors.transparent, elevation: 4,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: green),
      textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(
        foregroundColor: green, textStyle: const TextStyle(fontFamily: bodyFont, fontWeight: FontWeight.w700),
      )),
      dividerTheme: const DividerThemeData(color: Color(0xffE2EAE3), thickness: 1),
      listTileTheme: const ListTileThemeData(iconColor: green, minVerticalPadding: 9),
      dataTableTheme: DataTableThemeData(
        headingRowColor: WidgetStateProperty.all(const Color(0xffEAF2EC)),
        dataRowMinHeight: 54,
        dataRowMaxHeight: 62,
        dividerThickness: 0.8,
        dataRowColor: WidgetStateProperty.resolveWith<Color?>((states) =>
          states.contains(WidgetState.selected) ? const Color(0xffDCEFE2) :
          states.contains(WidgetState.hovered) ? const Color(0xffF3F8F4) : null),
        headingTextStyle: const TextStyle(fontWeight: FontWeight.w700, color: green, fontSize: 12),
        dataTextStyle: const TextStyle(fontSize: 13, color: ink),
      ),
      textTheme: base.textTheme.copyWith(
        headlineSmall: base.textTheme.headlineSmall?.copyWith(
          fontFamily: headingFont,
          color: green,
        ),
        titleLarge: base.textTheme.titleLarge?.copyWith(
          fontFamily: headingFont,
          color: green,
        ),
        bodyMedium: base.textTheme.bodyMedium?.copyWith(fontSize: 14),
        labelLarge: base.textTheme.labelLarge?.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),

      cardTheme: CardThemeData(
        color: card,
        elevation: 1,
        shadowColor: const Color(0x24123B2D),
        surfaceTintColor: Colors.transparent,
        margin: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xffE1E7E3)),
        ),
      ),
      expansionTileTheme: const ExpansionTileThemeData(
        shape: Border(),
        collapsedShape: Border(),
        iconColor: green,
        collapsedIconColor: green,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: green,
          selectedForegroundColor: Colors.white,
          side: const BorderSide(color: Color(0xffD5DED8)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: card,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: const TextStyle(fontFamily: headingFont, fontSize: 22, color: green),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xffFBFCFA),
        floatingLabelStyle: const TextStyle(color: green, fontWeight: FontWeight.w700),
        errorBorder: OutlineInputBorder(
          borderSide: const BorderSide(color: Color(0xffB63830)),
          borderRadius: BorderRadius.circular(12),
        ),
        enabledBorder: OutlineInputBorder(
          borderSide: const BorderSide(color: Color(0xffBBCDC0)),
          borderRadius: BorderRadius.circular(12),
        ),
        focusedBorder: OutlineInputBorder(
          borderSide: const BorderSide(color: green, width: 1.7),
          borderRadius: BorderRadius.circular(12),
        ),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 14,
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        selectedColor: const Color(0xffDAEDDF),
        checkmarkColor: green,
        secondaryLabelStyle: const TextStyle(color: green, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(44, 44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(44, 44),
          foregroundColor: green,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }
}

/// Lays tiles out in balanced rows that fill the available width
/// (5 tiles on 4 columns → 3 + 2, never 4 + 1).
class EvenGrid extends StatelessWidget {
  const EvenGrid({
    super.key,
    required this.children,
    this.minTileWidth = 200,
    this.spacing = 12,
  });
  final List<Widget> children;
  final double minTileWidth, spacing;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final n = children.length;
      if (n == 0) return const SizedBox.shrink();
      final fit = ((box.maxWidth + spacing) / (minTileWidth + spacing))
          .floor()
          .clamp(1, n);
      final rows = (n / fit).ceil();
      final columns = (n / rows).ceil();
      final width = (box.maxWidth - spacing * (columns - 1)) / columns;
      return Wrap(
        spacing: spacing,
        runSpacing: spacing,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}
