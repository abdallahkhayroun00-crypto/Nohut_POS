/// The date and time pickers of the phone app: digits 0-9 in Arabic too, the
/// week starts on Monday and the clock has 24 hours (owner 2026-12-22).
library;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart' show initializeDateFormatting;
import 'package:intl/intl.dart' show DateFormat, NumberFormat;

import 'tr.dart' show AppLang;

/// British English: Monday first and 24 hours, as in Türkiye.
Locale localeOf(AppLang l) => l == AppLang.en ? const Locale('en', 'GB') : Locale(l.name);
final appLocales = [for (final l in AppLang.values) localeOf(l)];

const appLocalizations = <LocalizationsDelegate<dynamic>>[
  _ArabicDates(), GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate];

class _ArabicDates extends LocalizationsDelegate<MaterialLocalizations> {
  const _ArabicDates();
  @override
  bool isSupported(Locale locale) => locale.languageCode == 'ar';
  @override
  Future<MaterialLocalizations> load(Locale locale) {
    DateFormat.useNativeDigitsByDefaultFor('ar', false);
    initializeDateFormatting('ar');
    DateFormat f(String pattern) => DateFormat(pattern, 'ar');
    return SynchronousFuture(_Arabic(
      fullYearFormat: f('y'), compactDateFormat: f('dd/MM/y'), shortDateFormat: f('d MMM y'), mediumDateFormat: f('EEE d MMM'),
      longDateFormat: f('EEEE d MMMM y'), yearMonthFormat: f('MMMM y'), shortMonthDayFormat: f('d MMM'),
      decimalFormat: NumberFormat.decimalPattern('en'), twoDigitZeroPaddedFormat: NumberFormat('00', 'en')));
  }
  @override
  bool shouldReload(_ArabicDates old) => false;
}

class _Arabic extends MaterialLocalizationAr {
  const _Arabic({required super.fullYearFormat, required super.compactDateFormat, required super.shortDateFormat, required super.mediumDateFormat,
    required super.longDateFormat, required super.yearMonthFormat, required super.shortMonthDayFormat, required super.decimalFormat,
    required super.twoDigitZeroPaddedFormat});
  @override
  int get firstDayOfWeekIndex => 1;
  @override
  TimeOfDayFormat get timeOfDayFormatRaw => TimeOfDayFormat.HH_colon_mm;
  @override
  String get cancelButtonLabel => 'إلغاء';
  @override
  String get okButtonLabel => 'تم';
}
