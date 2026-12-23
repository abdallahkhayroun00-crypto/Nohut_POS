import 'package:flutter/material.dart';

/// Original QR menu identity. Fonts and logo are bundled for offline use.
abstract final class NohutBrand {
  static const green = Color(0xff123B2D);
  static const gold = Color(0xffC7A15D);
  static const cream = Color(0xffF7F5EE);
  static const card = Color(0xffFFFFFF);
  static const ink = Color(0xff18372C);
  static const muted = Color(0xff65736C);

  // One colour per meaning, on every screen, card and pop-up (owner
  // 2026-12-22). Platform, market and chart colours are the only others.
  static const danger = Color(0xffA3402E), dangerSoft = Color(0xffFBE9E6), dangerLine = Color(0xffF0D2CC);
  static const success = Color(0xff1E6A46), successSoft = Color(0xffE3F2E8);
  static const warning = Color(0xff8A5A0C), warningSoft = Color(0xffFFF3DA), warningLine = Color(0xffE9D3A0);
  static const info = Color(0xff325577), infoSoft = Color(0xffE9F0F5);
  static const paid = Color(0xff2C6E86), paidSoft = Color(0xffE3F1F5);
  static const greenLight = Color(0xff1E5A43);
  static const line = Color(0xffE1E7E3), lineSoft = Color(0xffEEF1EC);
  static const fill = Color(0xffF3F6F2), faint = Color(0xffA3AEA7);

  /// Corners: cards and panels, then buttons, inputs and chips.
  static const radius = 14.0, controlRadius = 12.0;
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
        outlineVariant: line,
        error: danger,
        onError: Colors.white,
        errorContainer: dangerSoft,
        onErrorContainer: danger,
        surfaceContainerLowest: card,
        surfaceContainerLow: card,
        surfaceContainer: fill,
        surfaceContainerHigh: fill,
        surfaceContainerHighest: fill,
        onSurfaceVariant: muted,
        surfaceTint: Colors.transparent,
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
        foregroundColor: green, minimumSize: const Size(44, 40),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(controlRadius)),
        textStyle: const TextStyle(fontFamily: bodyFont, fontWeight: FontWeight.w700),
      )),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : faint),
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? fill
            : s.contains(WidgetState.selected) ? green : fill),
        trackOutlineColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) && !s.contains(WidgetState.disabled) ? green : const Color(0xffC9D3CC)),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) && !s.contains(WidgetState.disabled) ? green : Colors.transparent),
        checkColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? faint : Colors.white),
        side: const BorderSide(color: faint, width: 1.6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      ),
      iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(controlRadius)))),
      tabBarTheme: const TabBarThemeData(
        labelColor: green, unselectedLabelColor: muted, indicatorColor: green, dividerColor: line,
        labelStyle: TextStyle(fontFamily: bodyFont, fontWeight: FontWeight.w700, fontSize: 14.5),
        unselectedLabelStyle: TextStyle(fontFamily: bodyFont, fontSize: 14.5),
      ),
      sliderTheme: const SliderThemeData(activeTrackColor: green, thumbColor: green, inactiveTrackColor: line),
      badgeTheme: const BadgeThemeData(backgroundColor: danger, textColor: Colors.white),
      textSelectionTheme: const TextSelectionThemeData(cursorColor: green,
        selectionColor: Color(0x40C7A15D), selectionHandleColor: green),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: card, surfaceTintColor: Colors.transparent,
        headerBackgroundColor: green, headerForegroundColor: Colors.white,
        headerHeadlineStyle: const TextStyle(fontFamily: headingFont, fontSize: 26),
        rangeSelectionBackgroundColor: successSoft,
        todayBorder: const BorderSide(color: gold, width: 1.6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: card, dialBackgroundColor: fill, dialHandColor: green,
        hourMinuteColor: WidgetStateColor.resolveWith((s) => s.contains(WidgetState.selected) ? green : fill),
        hourMinuteTextColor: WidgetStateColor.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : ink),
        hourMinuteShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(controlRadius)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      ),
      dividerTheme: const DividerThemeData(color: line, thickness: 1),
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
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        margin: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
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
          side: const BorderSide(color: line),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(controlRadius)),
          textStyle: const TextStyle(fontFamily: bodyFont, fontSize: 14, fontWeight: FontWeight.w600),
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
          borderSide: const BorderSide(color: danger),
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
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(controlRadius)),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 14,
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        selectedColor: green,
        backgroundColor: Colors.white,
        side: const BorderSide(color: line),
        checkmarkColor: Colors.white,
        labelStyle: _chipLabel,
        secondaryLabelStyle: _chipLabel,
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

/// White on the green of a chosen chip, ink otherwise.
final _chipLabel = TextStyle(fontFamily: NohutBrand.bodyFont, fontSize: 13.5, fontWeight: FontWeight.w600,
  color: WidgetStateColor.resolveWith((states) => states.contains(WidgetState.disabled) ? NohutBrand.faint
    : states.contains(WidgetState.selected) ? Colors.white : NohutBrand.ink));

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
