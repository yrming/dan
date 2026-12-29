/// Parses a Fanfou creation timestamp, or returns `null` when unparseable.
DateTime? tryParseFanfouCreatedAt(String source) {
  final normalized = source.trim();
  if (normalized.isEmpty) return null;

  final isoDate = DateTime.tryParse(normalized);
  if (isoDate != null) return isoDate.toLocal();

  return _parseTwitterDate(normalized) ?? _parseRfc1123Date(normalized);
}

DateTime? _parseTwitterDate(String source) {
  final match = _twitterDatePattern.firstMatch(source);
  if (match == null) return null;

  return _dateTimeFromParts(
    year: match.group(7),
    monthName: match.group(1),
    day: match.group(2),
    hour: match.group(3),
    minute: match.group(4),
    second: match.group(5),
    timeZone: match.group(6),
  );
}

DateTime? _parseRfc1123Date(String source) {
  final match = _rfc1123DatePattern.firstMatch(source);
  if (match == null) return null;

  return _dateTimeFromParts(
    year: match.group(3),
    monthName: match.group(2),
    day: match.group(1),
    hour: match.group(4),
    minute: match.group(5),
    second: match.group(6),
    timeZone: match.group(7),
  );
}

DateTime? _dateTimeFromParts({
  required String? year,
  required String? monthName,
  required String? day,
  required String? hour,
  required String? minute,
  required String? second,
  required String? timeZone,
}) {
  final month = _monthByName[monthName];
  final timeZoneOffset = _timeZoneOffset(timeZone);
  if (month == null || timeZoneOffset == null) return null;

  final parsedYear = int.tryParse(year ?? '');
  final parsedDay = int.tryParse(day ?? '');
  final parsedHour = int.tryParse(hour ?? '');
  final parsedMinute = int.tryParse(minute ?? '');
  final parsedSecond = int.tryParse(second ?? '');
  if (parsedYear == null ||
      parsedDay == null ||
      parsedHour == null ||
      parsedMinute == null ||
      parsedSecond == null) {
    return null;
  }

  return DateTime.utc(
    parsedYear,
    month,
    parsedDay,
    parsedHour,
    parsedMinute,
    parsedSecond,
  ).subtract(timeZoneOffset).toLocal();
}

Duration? _timeZoneOffset(String? source) {
  if (source == null || source == 'GMT' || source == 'UTC') {
    return Duration.zero;
  }

  final match = _timeZoneOffsetPattern.firstMatch(source);
  if (match == null) return null;

  final hours = int.tryParse(match.group(2)!);
  final minutes = int.tryParse(match.group(3)!);
  final offset = Duration(hours: hours ?? 0, minutes: minutes ?? 0);
  return match.group(1) == '-' ? -offset : offset;
}

final _twitterDatePattern = RegExp(
  r'^[A-Za-z]{3}\s+([A-Za-z]{3})\s+(\d{1,2})\s+'
  r'(\d{2}):(\d{2}):(\d{2})\s+([+-]\d{4}|GMT|UTC)\s+(\d{4})$',
);

final _rfc1123DatePattern = RegExp(
  r'^[A-Za-z]{3},\s+(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+'
  r'(\d{2}):(\d{2}):(\d{2})\s+([+-]\d{4}|GMT|UTC)$',
);

final _timeZoneOffsetPattern = RegExp(r'^([+-])(\d{2})(\d{2})$');

const _monthByName = {
  'Jan': 1,
  'Feb': 2,
  'Mar': 3,
  'Apr': 4,
  'May': 5,
  'Jun': 6,
  'Jul': 7,
  'Aug': 8,
  'Sep': 9,
  'Oct': 10,
  'Nov': 11,
  'Dec': 12,
};
