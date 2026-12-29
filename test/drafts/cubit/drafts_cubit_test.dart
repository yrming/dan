import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:dan/drafts/drafts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:status_repository/status_repository.dart';

class _MockStatusDraftRepository extends Mock implements StatusDraftRepository;

void main() {
  group(DraftsCubit, () {
    late StatusDraftRepository draftRepository;

    setUp(() {
      draftRepository = _MockStatusDraftRepository();
    });

    DraftsCubit buildSubject({String? accountId = 'account-a'}) {
      return DraftsCubit(
        draftRepository: draftRepository,
        accountId: accountId,
      );
    }

    group('load', () {
      blocTest<DraftsCubit, DraftsState>(
        'emits empty success without reading storage when accountId is null',
        build: () => buildSubject(accountId: null),
        act: (cubit) => cubit.load(),
        expect: () => [DraftsState(status: DraftsStatus.success)],
        verify: (_) => verifyZeroInteractions(draftRepository),
      );

      blocTest<DraftsCubit, DraftsState>(
        'emits [loading, success] with drafts ordered from repository',
        setUp: () {
          when(() => draftRepository.list('account-a'))
              .thenAnswer((_) async => [_firstDraft, _secondDraft]);
        },
        build: buildSubject,
        act: (cubit) => cubit.load(),
        expect: () => [
          DraftsState(status: DraftsStatus.loading),
          DraftsState(
            status: DraftsStatus.success,
            drafts: [_firstDraft, _secondDraft],
          ),
        ],
        verify: (_) =>
            verify(() => draftRepository.list('account-a')).called(1),
      );

      blocTest<DraftsCubit, DraftsState>(
        'emits [loading, failure] when loading drafts throws',
        setUp: () {
          when(() => draftRepository.list('account-a'))
              .thenThrow(Exception('disk'));
        },
        build: buildSubject,
        act: (cubit) => cubit.load(),
        expect: () => [
          DraftsState(status: DraftsStatus.loading),
          DraftsState(status: DraftsStatus.failure),
        ],
        errors: () => [isA<Exception>()],
      );
    });

    group('deleteDraft', () {
      blocTest<DraftsCubit, DraftsState>(
        'removes the deleted draft from state when delete succeeds',
        setUp: () {
          when(() => draftRepository.delete('account-a', _firstDraft.id))
              .thenAnswer((_) async {});
        },
        build: buildSubject,
        seed: () => DraftsState(
          status: DraftsStatus.success,
          drafts: [_firstDraft, _secondDraft],
        ),
        act: (cubit) => cubit.deleteDraft(_firstDraft.id),
        expect: () => [
          DraftsState(
            status: DraftsStatus.success,
            drafts: [_firstDraft, _secondDraft],
            deletingIds: {_firstDraft.id},
          ),
          DraftsState(status: DraftsStatus.success, drafts: [_secondDraft]),
        ],
        verify: (_) {
          verify(() => draftRepository.delete('account-a', _firstDraft.id))
              .called(1);
        },
      );

      blocTest<DraftsCubit, DraftsState>(
        'ignores duplicate delete requests while a delete is in flight',
        build: buildSubject,
        seed: () =>
            DraftsState(status: DraftsStatus.success, drafts: [_firstDraft]),
        act: (cubit) async {
          final completer = Completer<void>();
          when(() => draftRepository.delete('account-a', _firstDraft.id))
              .thenAnswer((_) => completer.future);
          final first = cubit.deleteDraft(_firstDraft.id);
          await cubit.deleteDraft(_firstDraft.id);
          completer.complete();
          await first;
        },
        expect: () => [
          DraftsState(
            status: DraftsStatus.success,
            drafts: [_firstDraft],
            deletingIds: {_firstDraft.id},
          ),
          DraftsState(status: DraftsStatus.success),
        ],
        verify: (_) {
          verify(() => draftRepository.delete('account-a', _firstDraft.id))
              .called(1);
        },
      );

      blocTest<DraftsCubit, DraftsState>(
        'keeps the draft and increments deleteFailureCount when delete fails',
        setUp: () {
          when(() => draftRepository.delete('account-a', _firstDraft.id))
              .thenThrow(Exception('disk'));
        },
        build: buildSubject,
        seed: () =>
            DraftsState(status: DraftsStatus.success, drafts: [_firstDraft]),
        act: (cubit) => cubit.deleteDraft(_firstDraft.id),
        expect: () => [
          DraftsState(
            status: DraftsStatus.success,
            drafts: [_firstDraft],
            deletingIds: {_firstDraft.id},
          ),
          DraftsState(
            status: DraftsStatus.success,
            drafts: [_firstDraft],
            deleteFailureCount: 1,
          ),
        ],
        errors: () => [isA<Exception>()],
      );
    });
  });
}

final _firstDraft = StatusDraft(
  id: 'draft-1',
  content: '第一条草稿',
  updatedAt: DateTime.utc(2026, 12, 29, 12),
);

final _secondDraft = StatusDraft(
  id: 'draft-2',
  content: '第二条草稿',
  updatedAt: DateTime.utc(2026, 12, 29, 11),
);
