import 'package:authentication_repository/authentication_repository.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:dan/authentication/authentication.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:dan/profile/view/follow_list_page.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:user_repository/user_repository.dart';

import '../../helpers/helpers.dart';

class _MockAuthenticationBloc
    extends MockBloc<AuthenticationEvent, AuthenticationState>
    implements AuthenticationBloc;

class _MockUserRepository extends Mock implements UserRepository;

void main() {
  const activeAccount = AuthenticatedAccount(
    id: 'me',
    name: 'Me',
    screenName: 'me',
  );
  const friend = UserProfile(id: 'alice', name: 'Alice', screenName: 'alice');

  group(FollowListPage, () {
    late AuthenticationBloc authenticationBloc;
    late UserRepository userRepository;

    setUp(() {
      authenticationBloc = _MockAuthenticationBloc();
      userRepository = _MockUserRepository();
      final authState = AuthenticationAuthenticated(
        AuthenticationSnapshot.authenticated(
          accounts: const [activeAccount],
          activeAccount: activeAccount,
        ),
      );
      when(() => authenticationBloc.state).thenReturn(authState);
      whenListen(
        authenticationBloc,
        Stream<AuthenticationState>.value(authState),
        initialState: authState,
      );
      when(() => userRepository.getFriends(any(), page: any(named: 'page')))
          .thenAnswer((_) async => const [friend]);
      when(() => userRepository.getFollowers(any(), page: any(named: 'page')))
          .thenAnswer((_) async => const [friend]);
    });

    Widget buildSubject({required bool followers}) {
      return MultiRepositoryProvider(
        providers: [
          RepositoryProvider<UserRepository>.value(value: userRepository),
        ],
        child: BlocProvider<AuthenticationBloc>.value(
          value: authenticationBloc,
          child: FollowListPage(userId: 'me', followers: followers),
        ),
      );
    }

    testWidgets('renders following title and loads friends', (tester) async {
      await tester.pumpApp(buildSubject(followers: false));
      await tester.pumpAndSettle();

      final context = tester.element(find.byType(FollowListPage));
      expect(find.text(context.l10n.userProfileFollowingLabel), findsOneWidget);
      expect(find.text('Alice'), findsOneWidget);
      verify(() => userRepository.getFriends('me')).called(1);
    });

    testWidgets('renders followers title and loads followers', (tester) async {
      await tester.pumpApp(buildSubject(followers: true));
      await tester.pumpAndSettle();

      final context = tester.element(find.byType(FollowListPage));
      expect(find.text(context.l10n.userProfileFollowersLabel), findsOneWidget);
      expect(find.text('Alice'), findsOneWidget);
      verify(() => userRepository.getFollowers('me')).called(1);
    });

    testWidgets('renders empty placeholder when unauthenticated', (
      tester,
    ) async {
      final unauth = AuthenticationUnauthenticated(
        AuthenticationSnapshot.unauthenticated(),
      );
      when(() => authenticationBloc.state).thenReturn(unauth);
      whenListen(
        authenticationBloc,
        Stream<AuthenticationState>.value(unauth),
        initialState: unauth,
      );

      await tester.pumpApp(buildSubject(followers: false));
      expect(find.byType(Scaffold), findsNothing);
    });
  });
}
