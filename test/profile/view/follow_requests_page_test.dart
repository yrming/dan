import 'package:bloc_test/bloc_test.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:dan/notifications/notifications.dart';
import 'package:dan/profile/profile.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:user_repository/user_repository.dart';

import '../../helpers/helpers.dart';

class _MockUserRepository extends Mock implements UserRepository;

class _MockNotificationCountsCubit extends MockCubit<NotificationCountsState>
    implements NotificationCountsCubit;

void main() {
  group(FollowRequestsPage, () {
    late UserRepository userRepository;
    late NotificationCountsCubit notificationCountsCubit;

    setUp(() {
      userRepository = _MockUserRepository();
      notificationCountsCubit = _MockNotificationCountsCubit();
      when(() => userRepository.getFollowRequests())
          .thenAnswer((_) async => const [_requester]);
      when(() => notificationCountsCubit.state)
          .thenReturn(const NotificationCountsInitial());
      when(() => notificationCountsCubit.refresh()).thenAnswer((_) async {});
    });

    testWidgets('renders title and loads incoming follow requests', (
      tester,
    ) async {
      await tester.pumpApp(
        RepositoryProvider<UserRepository>.value(
          value: userRepository,
          child: BlocProvider<NotificationCountsCubit>.value(
            value: notificationCountsCubit,
            child: const FollowRequestsPage(),
          ),
        ),
      );
      await tester.pump();

      final context = tester.element(find.byType(FollowRequestsPage));
      expect(find.byType(AppSubpageAppBar), findsOneWidget);
      expect(
        find.text(context.l10n.userProfileFollowRequestsLabel),
        findsOneWidget,
      );
      expect(find.byType(FollowRequestsView), findsOneWidget);
      expect(find.text(_requester.name), findsOneWidget);
      verify(() => userRepository.getFollowRequests()).called(1);
    });
  });
}

const _requester = UserProfile(
  id: 'requester-1',
  name: 'Requester',
  screenName: 'requester',
);
