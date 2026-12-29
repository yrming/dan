import 'dart:typed_data';

import 'package:mocktail/mocktail.dart';
import 'package:status_draft_storage/status_draft_storage.dart';
import 'package:status_repository/status_repository.dart';
import 'package:test/test.dart';

class _MockStorage extends Mock implements StatusDraftStorage;

void main() {
  group(StatusDraftRepository, () {
    late StatusDraftStorage storage;
    late StatusDraftRepository repository;
    final fixedNow = DateTime.utc(2026, 12, 29, 12, 30);

    setUpAll(() {
      registerFallbackValue(
        StoredStatusDraft(content: '', updatedAt: DateTime.utc(2026)),
      );
    });

    setUp(() {
      storage = _MockStorage();
      repository = StatusDraftRepository(storage: storage, now: () => fixedNow);
    });

    group('list', () {
      test('maps stored draft metadata into an unmodifiable list', () async {
        final timestamp = DateTime.utc(2026, 12, 29, 10);
        when(() => storage.list('a')).thenAnswer(
          (_) async => [
            StoredStatusDraft(
              id: 'draft-1',
              content: '内容',
              updatedAt: timestamp,
              photoPath: '/a.png',
            ),
          ],
        );

        final drafts = await repository.list('a');

        expect(drafts, [
          StatusDraft(
            id: 'draft-1',
            content: '内容',
            updatedAt: timestamp,
            photoPath: '/a.png',
          ),
        ]);
        expect(
          () => drafts.add(StatusDraft(content: 'x')),
          throwsUnsupportedError,
        );
        verify(() => storage.list('a')).called(1);
      });

      test('wraps storage failures in $StatusRepositoryDraftFailure', () async {
        when(() => storage.list('a')).thenThrow(Exception('unavailable'));
        await expectLater(
          repository.list('a'),
          throwsA(isA<StatusRepositoryDraftFailure>()),
        );
      });
    });

    group('load', () {
      test('maps saved text and photo into an immutable draft', () async {
        final bytes = Uint8List.fromList([1, 2]);
        final timestamp = DateTime.utc(2026, 12, 29, 11);
        when(() => storage.read('a', 'draft-1')).thenAnswer(
          (_) async => StoredStatusDraft(
            id: 'draft-1',
            content: '内容',
            updatedAt: timestamp,
            photoPath: '/a.png',
            photoBytes: bytes,
          ),
        );

        final draft = (await repository.load('a', 'draft-1'))!;
        bytes[0] = 9;

        expect(draft.id, 'draft-1');
        expect(draft.content, '内容');
        expect(draft.updatedAt, timestamp);
        expect(draft.photoPath, '/a.png');
        expect(draft.photoBytes, [1, 2]);
        verify(() => storage.read('a', 'draft-1')).called(1);
      });

      test('returns null when the draft does not exist', () async {
        when(() => storage.read('a', 'missing')).thenAnswer((_) async => null);
        expect(await repository.load('a', 'missing'), isNull);
      });

      test('rejects empty accountId or draftId', () async {
        await expectLater(repository.load('', 'draft-1'), throwsArgumentError);
        await expectLater(repository.load('a', '   '), throwsArgumentError);
      });

      test('wraps storage failures in $StatusRepositoryDraftFailure', () async {
        when(() => storage.read('a', 'draft-1'))
            .thenThrow(Exception('unavailable'));
        await expectLater(
          repository.load('a', 'draft-1'),
          throwsA(isA<StatusRepositoryDraftFailure>()),
        );
      });
    });

    group('save, delete, and clearAll', () {
      test(
        'stamps current UTC time when updatedAt is omitted and returns saved '
        'draft',
        () async {
          when(() => storage.write('a', any())).thenAnswer(
            (_) async => StoredStatusDraft(
              id: 'draft-new',
              content: ' 内容 ',
              updatedAt: fixedNow,
            ),
          );

          final saved = await repository.save(
            'a',
            StatusDraft(content: ' 内容 '),
          );

          final captured =
              verify(() => storage.write('a', captureAny())).captured.single
                  as StoredStatusDraft;
          expect(captured.id, '');
          expect(captured.content, ' 内容 ');
          expect(captured.updatedAt, fixedNow);
          expect(saved.id, 'draft-new');
          expect(saved.updatedAt, fixedNow);
        },
      );

      test('deletes a single draft or clears all drafts', () async {
        when(() => storage.delete('a', 'draft-1')).thenAnswer((_) async {});
        when(() => storage.deleteAll('a')).thenAnswer((_) async {});

        await repository.delete('a', 'draft-1');
        await repository.clearAll('a');

        verify(() => storage.delete('a', 'draft-1')).called(1);
        verify(() => storage.deleteAll('a')).called(1);
      });

      test('wraps delete and clearAll failures', () async {
        when(() => storage.delete('a', 'draft-1')).thenThrow(Exception('disk'));
        when(() => storage.deleteAll('a')).thenThrow(Exception('disk'));

        await expectLater(
          repository.delete('a', 'draft-1'),
          throwsA(isA<StatusRepositoryDraftFailure>()),
        );
        await expectLater(
          repository.clearAll('a'),
          throwsA(isA<StatusRepositoryDraftFailure>()),
        );
      });
    });
  });
}
