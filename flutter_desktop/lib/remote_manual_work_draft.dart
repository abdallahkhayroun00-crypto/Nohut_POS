/// Review-only local input validation for a future authenticated employee
/// Mesai editor. No account, network, persistence or authorization logic.
/// Server remains authoritative for ownership, overlap and revision checks.
class RemoteManualWorkDraft {
  const RemoteManualWorkDraft({
    required this.date, required this.start, required this.end,
    this.note = '',
  });
  final String date, start, end, note;

  /// Match current Windows workforce rules, interpreting entered times in
  /// the restaurant's Istanbul business clock (UTC+03:00).
  int validate({required DateTime now}) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date)) {
      throw const FormatException('Tarih ve saat gerekli');
    }
    final day = DateTime.tryParse(date);
    if (day == null || day.toIso8601String().substring(0, 10) != date) {
      throw const FormatException('Tarih ve saat gerekli');
    }
    int minuteOf(String value) {
      final match = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$').firstMatch(value);
      if (match == null) throw const FormatException('Tarih ve saat gerekli');
      return int.parse(match.group(1)!) * 60 + int.parse(match.group(2)!);
    }
    final a = minuteOf(start), b = minuteOf(end);
    final span = b > a ? b - a : b + 1440 - a;
    final began = DateTime.utc(day.year, day.month, day.day)
        .add(Duration(minutes: a - 180));
    final finished = began.add(Duration(minutes: span));
    if (finished.isAfter(now.toUtc().add(const Duration(minutes: 5)))) {
      throw const FormatException('Gelecek saat için mesai girilemez');
    }
    if (began.isBefore(now.toUtc().subtract(const Duration(days: 400)))) {
      throw const FormatException('Tarih çok eski');
    }
    if (note.trim().length > 200) throw const FormatException('Not çok uzun');
    return span;
  }
}
