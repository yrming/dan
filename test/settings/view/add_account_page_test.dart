import 'dart:async';

import 'package:authentication_repository/authentication_repository.dart';
import 'package:dan/app/navigation/navigation.dart';
import 'package:dan/authentication/authentication.dart';
import 'package:dan/login/login.dart';
import 'package:dan/settings/settings.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/helpers.dart';

class _MockAuthenticationRepository extends Mock
    implements AuthenticationRepository;

class _MockOAuthAuthorizationService extends Mock
    implements OAuthAuthorizationService;

void main() {
  group(AddAccountPage, () {
    late AuthenticationRepository authenticationRepository;
    late OAuthAuthorizationService oauthAuthorizationService;

    setUpAll(() {
      registerFallbackValue(Uri.parse('dev.yrm.dan://oauth/callback'));
    });

    setUp(() {
      authenticationRepository = _MockAuthenticationRepository();
      oauthAuthorizationService = _MockOAuthAuthorizationService();
      when(() => oauthAuthorizationService.callbackUri)
          .thenReturn(Uri.parse('dev.yrm.dan://oauth/callback'));
      when(() => authenticationRepository.cancelOAuthAuthorization())
          .thenReturn(null);
    });

    testWidgets('navigates to home when OAuth login succeeds', (tester) async {
      final authorizeUri = Uri.parse('https://fanfou.com/oauth/authorize');
      final callbackUri = Uri.parse(
        'dev.yrm.dan://oauth/callback?oauth_token=token&oauth_verifier=123',
      );
      when(
        () => authenticationRepository.beginOAuthAuthorization(
          callbackUri: any(named: 'callbackUri'),
        ),
      ).thenAnswer((_) async => authorizeUri);
      when(() => oauthAuthorizationService.authorize(authorizeUri))
          .thenAnswer((_) async => callbackUri);
      when(
        () => authenticationRepository.completeOAuthAuthorization(callbackUri),
      ).thenAnswer((_) async => _account);

      final router = GoRouter(
        initialLocation: '/settings/add-account',
        routes: [
          GoRoute(
            path: AppRoutePath.home,
            builder: (_, _) => const Scaffold(body: Text('home-screen')),
          ),
          GoRoute(
            path: '/settings/add-account',
            builder: (_, _) => const AddAccountPage(),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpRouterApp(
        router,
        wrapper: (child) => MultiRepositoryProvider(
          providers: [
            RepositoryProvider<AuthenticationRepository>.value(
              value: authenticationRepository,
            ),
            RepositoryProvider<OAuthAuthorizationService>.value(
              value: oauthAuthorizationService,
            ),
          ],
          child: child,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(LoginView), findsOneWidget);
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(find.text('home-screen'), findsOneWidget);
      expect(router.state.uri.path, AppRoutePath.home);
    });

    testWidgets('pops when the close action is tapped', (tester) async {
      final router = GoRouter(
        initialLocation: '/settings',
        routes: [
          GoRoute(
            path: '/settings',
            builder: (_, _) => const Scaffold(body: Text('settings-screen')),
            routes: [
              GoRoute(
                path: 'add-account',
                builder: (_, _) => const AddAccountPage(),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpRouterApp(
        router,
        wrapper: (child) => MultiRepositoryProvider(
          providers: [
            RepositoryProvider<AuthenticationRepository>.value(
              value: authenticationRepository,
            ),
            RepositoryProvider<OAuthAuthorizationService>.value(
              value: oauthAuthorizationService,
            ),
          ],
          child: child,
        ),
      );
      unawaited(router.push('/settings/add-account'));
      await tester.pumpAndSettle();

      expect(find.byType(AddAccountPage), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      expect(find.byType(AddAccountPage), findsNothing);
      expect(find.text('settings-screen'), findsOneWidget);
    });
  });
}

const _account = AuthenticatedAccount(
  id: 'account-2',
  name: 'Second Account',
  screenName: 'second',
);
