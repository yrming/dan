import 'package:dan/app/widgets/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('formatFanfouTimestamp', () {
    final fixedNow = DateTime(2026, 6, 15, 14, 30);

    test('formats minutes ago without spacing', () {
      final source = fixedNow
          .subtract(const Duration(minutes: 5))
          .toIso8601String();
      expect(formatFanfouTimestamp(source, now: fixedNow), '5分钟前');
    });

    test('formats hours ago without spacing', () {
      final source = fixedNow
          .subtract(const Duration(hours: 3))
          .toIso8601String();
      expect(formatFanfouTimestamp(source, now: fixedNow), '3小时前');
    });

    test(
      'formats yesterday by calendar day rather than 24-48 hour duration',
      () {
        final eveningNow = DateTime(2026, 6, 15, 22);
        final yesterdayMorning = DateTime(2026, 6, 14, 8).toIso8601String();
        final twoDaysAgoLateNight = DateTime(2026, 6, 13, 23).toIso8601String();

        expect(formatFanfouTimestamp(yesterdayMorning, now: eveningNow), '昨天');
        expect(
          formatFanfouTimestamp(twoDaysAgoLateNight, now: eveningNow),
          '6 月 13 日',
        );
      },
    );

    test('formats a same-year date with digit-Chinese spacing', () {
      final created = DateTime(2026, 6, 5, 10);
      final source = created.toIso8601String();
      expect(
        formatFanfouTimestamp(source, compactCalendarDate: true, now: fixedNow),
        '6月5日',
      );
      expect(formatFanfouTimestamp(source, now: fixedNow), '6 月 5 日');
    });

    test('formats an earlier-year date with digit-Chinese spacing', () {
      final source = DateTime(2025, 1, 5).toIso8601String();
      expect(
        formatFanfouTimestamp(source, compactCalendarDate: true, now: fixedNow),
        '2025年1月5日',
      );
      expect(formatFanfouTimestamp(source, now: fixedNow), '2025 年 1 月 5 日');
    });

    test('returns the source unchanged when it cannot be parsed', () {
      expect(formatFanfouTimestamp('not a date', now: fixedNow), 'not a date');
    });
  });

  group('formatConversationTimestamp', () {
    final fixedNow = DateTime(2026, 6, 15, 14, 30);

    test('formats today, yesterday, same-year, and earlier-year chats', () {
      expect(
        formatConversationTimestamp(
          DateTime(2026, 6, 15, 9, 5).toIso8601String(),
          now: fixedNow,
        ),
        '09:05',
      );
      expect(
        formatConversationTimestamp(
          DateTime(2026, 6, 14, 21, 15).toIso8601String(),
          now: fixedNow,
        ),
        '昨天 21:15',
      );
      expect(
        formatConversationTimestamp(
          DateTime(2026, 3, 2, 8, 4).toIso8601String(),
          now: fixedNow,
        ),
        '3月2日 08:04',
      );
      expect(
        formatConversationTimestamp(
          DateTime(2025, 12, 31, 23, 59).toIso8601String(),
          now: fixedNow,
        ),
        '2025年12月31日 23:59',
      );
    });
  });

  group('formatFanfouCalendarDate', () {
    test('formats an ISO timestamp as an absolute date', () {
      expect(formatFanfouCalendarDate('2023-01-05T12:00:00'), '2023年1月5日');
    });

    test('formats a Twitter-style Fanfou timestamp in local timezone', () {
      const raw = 'Wed Jan 04 12:00:00 +0000 2023';
      final local = tryParseFanfouCreatedAt(raw)!;
      expect(
        formatFanfouCalendarDate(raw),
        '${local.year}年${local.month}月${local.day}日',
      );
    });

    test('returns the source unchanged when it cannot be parsed', () {
      expect(formatFanfouCalendarDate('not a date'), 'not a date');
    });
  });

  group('formatFanfouDateTime', () {
    test('formats an ISO timestamp as an absolute date and time', () {
      final createdAt = DateTime(2023, 1, 5, 3, 4);
      expect(
        formatFanfouDateTime(createdAt.toIso8601String()),
        '2023年1月5日 03:04',
      );
    });

    test('formats a Twitter-style Fanfou timestamp', () {
      final createdAt = tryParseFanfouCreatedAt(
        'Wed Jan 04 12:03:00 +0000 2023',
      )!;
      expect(
        formatFanfouDateTime('Wed Jan 04 12:03:00 +0000 2023'),
        '${createdAt.year}年${createdAt.month}月${createdAt.day}日 '
        '${createdAt.hour.toString().padLeft(2, '0')}:'
        '${createdAt.minute.toString().padLeft(2, '0')}',
      );
    });

    test('returns the source unchanged when it cannot be parsed', () {
      expect(formatFanfouDateTime('not a date'), 'not a date');
    });
  });
}
