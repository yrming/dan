import 'package:appearance_repository/appearance_repository.dart';
import 'package:authentication_repository/authentication_repository.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:dan/app/navigation/navigation.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/appearance/appearance.dart';
import 'package:dan/authentication/authentication.dart';
import 'package:dan/blacklist/blacklist.dart';
import 'package:dan/home/home.dart';
import 'package:dan/notifications/notifications.dart';
import 'package:dan/profile/profile.dart';
import 'package:dan/settings/settings.dart';
import 'package:direct_message_repository/direct_message_repository.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:status_repository/status_repository.dart' as status_repository;
import 'package:user_repository/user_repository.dart';

import '../../helpers/helpers.dart';

class _MockAuthenticationBloc
    extends MockBloc<AuthenticationEvent, AuthenticationState>
    implements AuthenticationBloc;

class _MockAppearanceCubit extends MockCubit<AppearanceState>
    implements AppearanceCubit;

class _MockNotificationCountsCubit extends MockCubit<NotificationCountsState>
    implements NotificationCountsCubit;

class _MockAuthenticationRepository extends Mock
    implements AuthenticationRepository;

class _MockStatusRepository extends Mock
    implements status_repository.StatusRepository;

class _MockUserRepository extends Mock implements UserRepository;

class _MockDirectMessageRepository extends Mock
    implements DirectMessageRepository;

void main() {
  group('createAppRouter', () {
    late AuthenticationBloc authenticationBloc;
    late AppearanceCubit appearanceCubit;
    late NotificationCountsCubit notificationCountsCubit;
    late AuthenticationRepository authenticationRepository;
    late status_repository.StatusRepository statusRepository;
    late UserRepository userRepository;
    late DirectMessageRepository directMessageRepository;
    late GoRouterRefreshStream refreshListenable;
    late GoRouter router;

    setUpAll(() {
      registerFallbackValue(_account);
    });

    setUp(() {
      authenticationBloc = _MockAuthenticationBloc();
      appearanceCubit = _MockAppearanceCubit();
      notificationCountsCubit = _MockNotificationCountsCubit();
      authenticationRepository = _MockAuthenticationRepository();
      statusRepository = _MockStatusRepository();
      userRepository = _MockUserRepository();
      directMessageRepository = _MockDirectMessageRepository();

      when(() => authenticationBloc.state).thenReturn(_authenticatedState);
      when(() => appearanceCubit.state).thenReturn(
        const AppearanceState(
          status: AppearanceStatus.success,
          settings: AppearanceSettings(),
        ),
      );
      when(() => notificationCountsCubit.state)
          .thenReturn(const NotificationCountsInitial());
      when(() => notificationCountsCubit.refresh()).thenAnswer((_) async {});
      when(() => statusRepository.statusChanges)
          .thenAnswer((_) => const Stream.empty());
      when(() => statusRepository.getHomeTimeline()).thenAnswer(
        (_) async =>
            status_repository.StatusPage(statuses: const [], hasMore: false),
      );
      when(() => userRepository.getCachedUser(any())).thenReturn(null);
      when(() => userRepository.getUser(any()))
          .thenAnswer((_) async => _otherProfile);
      when(
        () => userRepository.isFollowing(
          userId: any(named: 'userId'),
          targetUserId: any(named: 'targetUserId'),
        ),
      ).thenAnswer((_) async => false);
      when(() => userRepository.getFriends(any(), page: any(named: 'page')))
          .thenAnswer((_) async => const []);
      when(() => userRepository.getFollowers(any(), page: any(named: 'page')))
          .thenAnswer((_) async => const []);
      when(() => userRepository.getBlockedUsers(page: any(named: 'page')))
          .thenAnswer((_) async => const []);
      when(() => userRepository.getFollowRequests(page: any(named: 'page')))
          .thenAnswer((_) async => const []);
      when(() => authenticationRepository.updateAccount(any()))
          .thenAnswer((_) async => _account);

      refreshListenable = GoRouterRefreshStream(authenticationBloc.stream);
      router = createAppRouter(
        authenticationBloc,
        refreshListenable: refreshListenable,
      );
    });

    tearDown(() {
      router.dispose();
      refreshListenable.dispose();
    });

    Future<void> pumpRouter(WidgetTester tester) async {
      await tester.pumpRouterApp(
        router,
        wrapper: (child) => MultiRepositoryProvider(
          providers: [
            RepositoryProvider<AuthenticationRepository>.value(
              value: authenticationRepository,
            ),
            RepositoryProvider<status_repository.StatusRepository>.value(
              value: statusRepository,
            ),
            RepositoryProvider<UserRepository>.value(value: userRepository),
            RepositoryProvider<DirectMessageRepository>.value(
              value: directMessageRepository,
            ),
          ],
          child: MultiBlocProvider(
            providers: [
              BlocProvider<AuthenticationBloc>.value(value: authenticationBloc),
              BlocProvider<AppearanceCubit>.value(value: appearanceCubit),
              BlocProvider<NotificationCountsCubit>.value(
                value: notificationCountsCubit,
              ),
            ],
            child: child,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows retry screen for unknown routes and returns home', (
      tester,
    ) async {
      await pumpRouter(tester);

      router.go('/unknown/deep/link');
      await tester.pumpAndSettle();

      expect(find.byType(AppRetryView), findsOneWidget);
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(find.byType(HomePage), findsOneWidget);
      expect(router.state.uri.path, AppRoutePath.home);
    });

    testWidgets(
      'opens profiles with static route names under /users/:userId without '
      'collision and redirects active account root to /mine',
      (tester) async {
        await pumpRouter(tester);

        router.go('/users/home');
        await tester.pumpAndSettle();
        expect(find.byType(UserProfilePage), findsOneWidget);
        expect(router.state.uri.path, '/users/home');

        router.go('/users/${_account.id}');
        await tester.pumpAndSettle();
        expect(find.byType(MinePage), findsOneWidget);
        expect(router.state.uri.path, AppRoutePath.mine);
      },
    );

    testWidgets(
      'routes following, followers, blacklist, follow requests, and settings '
      'subpages cleanly',
      (tester) async {
        await pumpRouter(tester);

        router.go('/following/other-user');
        await tester.pumpAndSettle();
        expect(find.byType(FollowListPage), findsOneWidget);

        router.go('/followers/other-user');
        await tester.pumpAndSettle();
        expect(find.byType(FollowListPage), findsOneWidget);

        router.go(AppRoutePath.blacklist);
        await tester.pumpAndSettle();
        expect(find.byType(BlacklistPage), findsOneWidget);

        router.go(AppRoutePath.followRequests);
        await tester.pumpAndSettle();
        expect(find.byType(FollowRequestsPage), findsOneWidget);

        router.go('/settings/about');
        await tester.pumpAndSettle();
        expect(find.byType(AboutPage), findsOneWidget);

        router.go('/settings/about/story');
        await tester.pumpAndSettle();
        expect(find.byType(AboutStoryPage), findsOneWidget);

        router.go('/settings/about/user-agreement');
        await tester.pumpAndSettle();
        expect(find.byType(LegalDocumentPage), findsOneWidget);

        router.go('/settings/about/privacy-policy');
        await tester.pumpAndSettle();
        expect(find.byType(LegalDocumentPage), findsOneWidget);
      },
    );
  });
}

const _account = AuthenticatedAccount(
  id: 'favorites',
  name: 'Account',
  screenName: 'account',
);

final _authenticatedState = AuthenticationAuthenticated(
  AuthenticationSnapshot.authenticated(
    accounts: const [_account],
    activeAccount: _account,
  ),
);

const _otherProfile = UserProfile(
  id: 'home',
  name: 'Home User',
  screenName: 'home',
);
