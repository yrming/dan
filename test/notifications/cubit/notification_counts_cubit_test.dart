import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:dan/notifications/notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:user_repository/user_repository.dart';

class _MockUserRepository extends Mock implements UserRepository;

void main() {
  group(NotificationCountsCubit, () {
    late UserRepository userRepository;

    setUp(() {
      userRepository = _MockUserRepository();
    });

    blocTest<NotificationCountsCubit, NotificationCountsState>(
      'loads notification counts after an account is verified',
      setUp: () {
        when(() => userRepository.getNotificationCounts())
            .thenAnswer((_) async => _counts);
      },
      build: () => NotificationCountsCubit(userRepository: userRepository),
      act: (cubit) => cubit.accountChanged('account-a'),
      expect: () => const [
        NotificationCountsLoadInProgress(),
        NotificationCountsLoadSuccess(counts: _counts),
      ],
      verify: (_) {
        verify(() => userRepository.getNotificationCounts()).called(1);
      },
    );

    blocTest<NotificationCountsCubit, NotificationCountsState>(
      'does not reload when the same account remains active',
      setUp: () {
        when(() => userRepository.getNotificationCounts())
            .thenAnswer((_) async => _counts);
      },
      build: () => NotificationCountsCubit(userRepository: userRepository),
      act: (cubit) async {
        await cubit.accountChanged('account-a');
        await cubit.accountChanged('account-a');
      },
      expect: () => const [
        NotificationCountsLoadInProgress(),
        NotificationCountsLoadSuccess(counts: _counts),
      ],
      verify: (_) {
        verify(() => userRepository.getNotificationCounts()).called(1);
      },
    );

    blocTest<NotificationCountsCubit, NotificationCountsState>(
      'clears notification counts when the account is signed out',
      build: () => NotificationCountsCubit(userRepository: userRepository),
      seed: () => const NotificationCountsLoadSuccess(counts: _counts),
      act: (cubit) => cubit.reset(),
      expect: () => const [NotificationCountsInitial()],
    );

    blocTest<NotificationCountsCubit, NotificationCountsState>(
      'keeps counters unavailable when loading fails',
      setUp: () {
        when(() => userRepository.getNotificationCounts())
            .thenThrow(StateError('offline'));
      },
      build: () => NotificationCountsCubit(userRepository: userRepository),
      act: (cubit) => cubit.accountChanged('account-a'),
      expect: () => const [
        NotificationCountsLoadInProgress(),
        NotificationCountsLoadFailure(),
      ],
    );

    group('refresh', () {
      blocTest<NotificationCountsCubit, NotificationCountsState>(
        'does nothing when no account is active',
        build: () => NotificationCountsCubit(userRepository: userRepository),
        act: (cubit) => cubit.refresh(),
        expect: () => const <NotificationCountsState>[],
        verify: (_) {
          verifyNever(() => userRepository.getNotificationCounts());
        },
      );

      blocTest<NotificationCountsCubit, NotificationCountsState>(
        'does nothing when the cubit is already closed',
        setUp: () {
          when(() => userRepository.getNotificationCounts())
              .thenAnswer((_) async => _counts);
        },
        build: () => NotificationCountsCubit(userRepository: userRepository),
        act: (cubit) async {
          await cubit.accountChanged('account-a');
          await cubit.close();
          await cubit.refresh();
        },
        expect: () => const [
          NotificationCountsLoadInProgress(),
          NotificationCountsLoadSuccess(counts: _counts),
        ],
        verify: (_) {
          verify(() => userRepository.getNotificationCounts()).called(1);
        },
      );

      blocTest<NotificationCountsCubit, NotificationCountsState>(
        'reloads counts for the active account while preserving current counts',
        setUp: () {
          var callCount = 0;
          when(() => userRepository.getNotificationCounts())
              .thenAnswer((_) async {
                callCount++;
                return callCount == 1 ? _counts : _refreshedCounts;
              });
        },
        build: () => NotificationCountsCubit(userRepository: userRepository),
        act: (cubit) async {
          await cubit.accountChanged('account-a');
          await cubit.refresh();
        },
        expect: () => const [
          NotificationCountsLoadInProgress(),
          NotificationCountsLoadSuccess(counts: _counts),
          NotificationCountsLoadInProgress(counts: _counts),
          NotificationCountsLoadSuccess(counts: _refreshedCounts),
        ],
        verify: (_) {
          verify(() => userRepository.getNotificationCounts()).called(2);
        },
      );

      blocTest<NotificationCountsCubit, NotificationCountsState>(
        'preserves previous counts when refresh fails',
        setUp: () {
          var callCount = 0;
          when(() => userRepository.getNotificationCounts())
              .thenAnswer((_) async {
                callCount++;
                if (callCount == 1) return _counts;
                throw StateError('offline');
              });
        },
        build: () => NotificationCountsCubit(userRepository: userRepository),
        act: (cubit) async {
          await cubit.accountChanged('account-a');
          await cubit.refresh();
        },
        expect: () => const [
          NotificationCountsLoadInProgress(),
          NotificationCountsLoadSuccess(counts: _counts),
          NotificationCountsLoadInProgress(counts: _counts),
          NotificationCountsLoadFailure(counts: _counts),
        ],
        verify: (_) {
          verify(() => userRepository.getNotificationCounts()).called(2);
        },
      );

      blocTest<NotificationCountsCubit, NotificationCountsState>(
        'ignores a stale refresh response after reset',
        build: () => NotificationCountsCubit(userRepository: userRepository),
        act: (cubit) async {
          final completer = Completer<UserNotificationCounts>();
          var callCount = 0;
          when(() => userRepository.getNotificationCounts()).thenAnswer((_) {
            callCount++;
            if (callCount == 1) return Future.syncValue(_counts);
            return completer.future;
          });

          await cubit.accountChanged('account-a');
          final refreshFuture = cubit.refresh();
          cubit.reset();
          completer.complete(_refreshedCounts);
          await refreshFuture;
        },
        expect: () => const [
          NotificationCountsLoadInProgress(),
          NotificationCountsLoadSuccess(counts: _counts),
          NotificationCountsLoadInProgress(counts: _counts),
          NotificationCountsInitial(),
        ],
      );

      blocTest<NotificationCountsCubit, NotificationCountsState>(
        'ignores a stale refresh failure after reset',
        build: () => NotificationCountsCubit(userRepository: userRepository),
        act: (cubit) async {
          final completer = Completer<UserNotificationCounts>();
          var callCount = 0;
          when(() => userRepository.getNotificationCounts()).thenAnswer((_) {
            callCount++;
            if (callCount == 1) return Future.syncValue(_counts);
            return completer.future;
          });

          await cubit.accountChanged('account-a');
          final refreshFuture = cubit.refresh();
          cubit.reset();
          completer.completeError(StateError('offline'));
          await refreshFuture;
        },
        expect: () => const [
          NotificationCountsLoadInProgress(),
          NotificationCountsLoadSuccess(counts: _counts),
          NotificationCountsLoadInProgress(counts: _counts),
          NotificationCountsInitial(),
        ],
      );
    });
  });
}

const _counts = UserNotificationCounts(
  mentions: 2,
  directMessages: 3,
  friendRequests: 4,
);

const _refreshedCounts = UserNotificationCounts(
  mentions: 5,
  directMessages: 6,
  friendRequests: 7,
);
