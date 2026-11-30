import 'package:flutter/material.dart';

/// Original QR menu identity. Fonts and logo are bundled for offline use.
abstract final class NohutBrand {
  static const green = Color(0xff123B2D);
  static const gold = Color(0xffC7A15D);
  static const goldDeep = Color(0xffA58336);
  static const greenDeep = Color(0xff0D2E23);
  static const line = Color(0xffE4E9E3);
  static const wash = Color(0xffF1F5F0);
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
      dividerTheme: const DividerThemeData(color: Color(0xffE2EAE3), thickness: 1),
      listTileTheme: const ListTileThemeData(iconColor: green, minVerticalPadding: 9),
      dataTableTheme: DataTableThemeData(
        headingRowColor: WidgetStateProperty.all(wash),
        dataRowMinHeight: 54,
        dataRowMaxHeight: 62,
        dividerThickness: 0.6,
        headingTextStyle: const TextStyle(fontWeight: FontWeight.w700, color: green, fontSize: 12),
        dataTextStyle: const TextStyle(fontSize: 13, color: ink),
      ),
      textTheme: base.textTheme.copyWith(
        headlineSmall: base.textTheme.headlineSmall?.copyWith(
          fontFamily: headingFont,
          color: green,
        ),
        titleLarge: base.textTheme.titleLarge?.copyWith(
          fontFamily: bodyFont,
          fontWeight: FontWeight.w700,
          fontSize: 20,
          color: green,
        ),
        titleMedium: base.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w700,
          color: ink,
        ),
        bodyMedium: base.textTheme.bodyMedium?.copyWith(fontSize: 14),
        labelLarge: base.textTheme.labelLarge?.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
      // Flat cards with a light outline everywhere (same as the new panels).
      cardTheme: CardThemeData(
        color: card,
        elevation: 1.5,
        shadowColor: const Color(0x14123B2D),
        surfaceTintColor: Colors.transparent,
        margin: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: line),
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
        elevation: 3,
        shadowColor: const Color(0x22123B2D),
        surfaceTintColor: Colors.transparent,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xffFBFCFA),
        enabledBorder: OutlineInputBorder(
          borderSide: const BorderSide(color: Color(0xffD3DED6)),
          borderRadius: BorderRadius.circular(14),
        ),
        focusedBorder: OutlineInputBorder(
          borderSide: const BorderSide(color: green, width: 1.8),
          borderRadius: BorderRadius.circular(14),
        ),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 14,
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        selectedColor: green,
        checkmarkColor: Colors.white,
        secondaryLabelStyle: const TextStyle(color: Colors.white),
        shape: const StadiumBorder(side: BorderSide(color: Color(0xffD3DED6))),
        backgroundColor: Colors.white,
        labelStyle: const TextStyle(fontFamily: bodyFont, fontWeight: FontWeight.w600, color: ink),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          textStyle: const TextStyle(fontFamily: bodyFont, fontWeight: FontWeight.w700, fontSize: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: green,
          side: const BorderSide(color: Color(0xffC3D2C8), width: 1.2),
          textStyle: const TextStyle(fontFamily: bodyFont, fontWeight: FontWeight.w700, fontSize: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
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
