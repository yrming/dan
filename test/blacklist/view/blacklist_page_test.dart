import 'package:authentication_repository/authentication_repository.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/authentication/authentication.dart';
import 'package:dan/blacklist/blacklist.dart';
import 'package:dan/l10n/l10n.dart';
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
  group(BlacklistPage, () {
    late AuthenticationBloc authenticationBloc;
    late UserRepository userRepository;

    setUp(() {
      authenticationBloc = _MockAuthenticationBloc();
      userRepository = _MockUserRepository();
      when(() => userRepository.getBlockedUsers())
          .thenAnswer((_) async => const [_blockedUser]);
    });

    Widget buildSubject() => RepositoryProvider<UserRepository>.value(
      value: userRepository,
      child: BlocProvider<AuthenticationBloc>.value(
        value: authenticationBloc,
        child: const BlacklistPage(),
      ),
    );

    testWidgets('renders an empty widget when unauthenticated', (tester) async {
      when(() => authenticationBloc.state).thenReturn(
        AuthenticationUnauthenticated(AuthenticationSnapshot.unauthenticated()),
      );

      await tester.pumpApp(buildSubject());

      expect(find.byType(BlacklistView), findsNothing);
      expect(find.byType(AppSubpageAppBar), findsNothing);
      verifyNever(
        () => userRepository.getBlockedUsers(page: any(named: 'page')),
      );
    });

    testWidgets('renders title and loads blocked users when authenticated', (
      tester,
    ) async {
      when(() => authenticationBloc.state).thenReturn(_authenticatedState);

      await tester.pumpApp(buildSubject());
      await tester.pump();

      final context = tester.element(find.byType(BlacklistPage));
      expect(find.byType(AppSubpageAppBar), findsOneWidget);
      expect(find.text(context.l10n.userProfileBlacklistLabel), findsOneWidget);
      expect(find.byType(BlacklistView), findsOneWidget);
      expect(find.text(_blockedUser.name), findsOneWidget);
      verify(() => userRepository.getBlockedUsers()).called(1);
    });
  });
}

const _account = AuthenticatedAccount(
  id: 'account-1',
  name: 'Account',
  screenName: 'account',
);

final _authenticatedState = AuthenticationAuthenticated(
  AuthenticationSnapshot.authenticated(
    accounts: const [_account],
    activeAccount: _account,
  ),
);

const _blockedUser = UserProfile(
  id: 'blocked-1',
  name: 'Blocked User',
  screenName: 'blocked',
);
