import 'package:dan/app/time/fanfou_timestamp_parser.dart';

export 'package:dan/app/time/fanfou_timestamp_parser.dart';

/// Formats a Fanfou creation timestamp for display.
///
/// [compactCalendarDate] removes spacing around calendar date units.
String formatFanfouTimestamp(
  String source, {
  bool compactCalendarDate = false,
  DateTime? now,
}) {
  final createdAt = tryParseFanfouCreatedAt(source);
  if (createdAt == null) return source;

  final reference = now ?? DateTime.now();
  final difference = reference.difference(createdAt);
  if (difference.isNegative || difference.inMinutes < 1) {
    return '刚刚';
  }
  if (difference.inHours < 1) {
    return '${difference.inMinutes}分钟前';
  }
  if (difference.inDays < 1) {
    return '${difference.inHours}小时前';
  }
  final startOfToday = DateTime.utc(
    reference.year,
    reference.month,
    reference.day,
  );
  final startOfThatDay = DateTime.utc(
    createdAt.year,
    createdAt.month,
    createdAt.day,
  );
  if (startOfToday.difference(startOfThatDay).inDays == 1) {
    return '昨天';
  }

  if (createdAt.year == reference.year) {
    return compactCalendarDate
        ? '${createdAt.month}月${createdAt.day}日'
        : '${createdAt.month} 月 ${createdAt.day} 日';
  }
  return compactCalendarDate
      ? '${createdAt.year}年${createdAt.month}月${createdAt.day}日'
      : '${createdAt.year} 年 ${createdAt.month} 月 ${createdAt.day} 日';
}

/// Formats a Fanfou creation timestamp for chat transcripts.
///
/// Mirrors the WeChat chat style: clock time for today, a `yesterday`
/// prefix for the previous day, and calendar dates beyond that.
String formatConversationTimestamp(String source, {DateTime? now}) {
  final createdAt = tryParseFanfouCreatedAt(source);
  if (createdAt == null) return source;

  String twoDigits(int value) => value.toString().padLeft(2, '0');
  final clockTime =
      '${twoDigits(createdAt.hour)}:${twoDigits(createdAt.minute)}';
  final reference = now ?? DateTime.now();
  final startOfToday = DateTime.utc(
    reference.year,
    reference.month,
    reference.day,
  );
  final startOfThatDay = DateTime.utc(
    createdAt.year,
    createdAt.month,
    createdAt.day,
  );
  final dayDifference = startOfToday.difference(startOfThatDay).inDays;

  if (dayDifference <= 0) return clockTime;
  if (dayDifference == 1) return '昨天 $clockTime';
  if (createdAt.year == reference.year) {
    return '${createdAt.month}月${createdAt.day}日 $clockTime';
  }
  return '${createdAt.year}年${createdAt.month}月${createdAt.day}日 $clockTime';
}

/// Formats a Fanfou timestamp as an absolute calendar date, for example
/// `2023年1月5日`, for contexts that do not use relative time.
String formatFanfouCalendarDate(String source) {
  final createdAt = tryParseFanfouCreatedAt(source);
  if (createdAt == null) return source;
  return '${createdAt.year}年${createdAt.month}月${createdAt.day}日';
}

/// Formats a Fanfou timestamp as an absolute date and clock time.
String formatFanfouDateTime(String source) {
  final createdAt = tryParseFanfouCreatedAt(source);
  if (createdAt == null) return source;

  String twoDigits(int value) => value.toString().padLeft(2, '0');
  return '${createdAt.year}年${createdAt.month}月${createdAt.day}日 '
      '${twoDigits(createdAt.hour)}:${twoDigits(createdAt.minute)}';
}
