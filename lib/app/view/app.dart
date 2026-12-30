import 'dart:async';

import 'package:appearance_repository/appearance_repository.dart';
import 'package:authentication_repository/authentication_repository.dart';
import 'package:dan/app/configuration/configuration.dart';
import 'package:dan/app/navigation/navigation.dart';
import 'package:dan/app/theme/theme.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/appearance/appearance.dart';
import 'package:dan/authentication/authentication.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:dan/notifications/notifications.dart';
import 'package:dan/status/status.dart';
import 'package:direct_message_repository/direct_message_repository.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:status_repository/status_repository.dart';
import 'package:user_repository/user_repository.dart';
import 'package:video_gif_repository/video_gif_repository.dart';

class App extends StatelessWidget {
  const new({
    required this.appearanceRepository,
    required this.authenticationRepository,
    required this.initialAppearanceSettings,
    required this.oauthAuthorizationService,
    required this.statusImageActionsService,
    required this.statusPhotoPicker,
    required this.statusVideoPicker,
    required this.videoGifRepository,
    required this.statusRepository,
    required this.statusDraftRepository,
    required this.directMessageRepository,
    required this.userRepository,
    this.appBuildInfo = const AppBuildInfo(),
    super.key,
  });

  final AppearanceRepository appearanceRepository;
  final AuthenticationRepository authenticationRepository;
  final AppearanceSettings initialAppearanceSettings;
  final OAuthAuthorizationService oauthAuthorizationService;
  final StatusImageActionsService statusImageActionsService;
  final StatusPhotoPicker statusPhotoPicker;
  final StatusVideoPicker statusVideoPicker;
  final VideoGifRepository videoGifRepository;
  final StatusRepository statusRepository;
  final StatusDraftRepository statusDraftRepository;
  final DirectMessageRepository directMessageRepository;
  final UserRepository userRepository;
  final AppBuildInfo appBuildInfo;

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider.value(value: appBuildInfo),
        RepositoryProvider.value(value: appearanceRepository),
        RepositoryProvider.value(value: authenticationRepository),
        RepositoryProvider.value(value: oauthAuthorizationService),
        RepositoryProvider.value(value: statusImageActionsService),
        RepositoryProvider.value(value: statusPhotoPicker),
        RepositoryProvider.value(value: statusVideoPicker),
        RepositoryProvider.value(value: videoGifRepository),
        RepositoryProvider.value(value: statusRepository),
        RepositoryProvider.value(value: statusDraftRepository),
        RepositoryProvider.value(value: directMessageRepository),
        RepositoryProvider.value(value: userRepository),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider(
            create: (_) => AppearanceCubit(
              appearanceRepository: appearanceRepository,
              initialSettings: initialAppearanceSettings,
            ),
          ),
          BlocProvider(
            create: (_) => AuthenticationBloc(
              authenticationRepository: authenticationRepository,
            )..add(const AuthenticationSubscriptionRequested()),
          ),
          BlocProvider(
            create: (_) =>
                NotificationCountsCubit(userRepository: userRepository),
          ),
        ],
        child: const AppView(),
      ),
    );
  }
}

class AppView extends StatefulWidget {
  const new({super.key});

  @override
  State<AppView> createState() => _AppViewState();
}

class _AppViewState extends State<AppView> {
  late GoRouter _router;
  late final GoRouterRefreshStream _routerRefreshStream;
  late final AppLifecycleListener _lifecycleListener;
  final List<GoRouter> _routersPendingDisposal = <GoRouter>[];
  String? _lastActiveAccountId;

  @override
  void initState() {
    super.initState();
    final authenticationBloc = context.read<AuthenticationBloc>();
    _lastActiveAccountId = _activeAccountId(authenticationBloc.state);
    _routerRefreshStream = GoRouterRefreshStream(authenticationBloc.stream);
    _router = createAppRouter(
      authenticationBloc,
      refreshListenable: _routerRefreshStream,
    );
    _lifecycleListener = AppLifecycleListener(onResume: _handleAppResumed);
    if (_lastActiveAccountId != null) {
      unawaited(
        context.read<NotificationCountsCubit>().accountChanged(
          _lastActiveAccountId!,
        ),
      );
    }
  }

  void _handleAppResumed() {
    unawaited(context.read<NotificationCountsCubit>().refresh());
  }

  void _replaceRouter() {
    final authenticationBloc = context.read<AuthenticationBloc>();
    final previousRouter = _router;
    final nextRouter = createAppRouter(
      authenticationBloc,
      refreshListenable: _routerRefreshStream,
    );
    _routersPendingDisposal.add(previousRouter);
    setState(() {
      _router = nextRouter;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_routersPendingDisposal.remove(previousRouter)) {
        previousRouter.dispose();
      }
    });
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    _router.dispose();
    for (final router in _routersPendingDisposal) {
      router.dispose();
    }
    _routersPendingDisposal.clear();
    _routerRefreshStream.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocListener(
      listeners: [
        BlocListener<AuthenticationBloc, AuthenticationState>(
          listenWhen: (previous, current) =>
              _activeAccountId(previous) != _activeAccountId(current),
          listener: (context, state) {
            final notificationCountsCubit = context
                .read<NotificationCountsCubit>();
            final userRepository = context.read<UserRepository>();
            final accountId = _activeAccountId(state);
            final previousAccountId = _lastActiveAccountId;
            _lastActiveAccountId = accountId;
            userRepository.clearCache();
            if (accountId == null) {
              notificationCountsCubit.reset();
            } else {
              unawaited(notificationCountsCubit.accountChanged(accountId));
            }
            if (accountId != null &&
                previousAccountId != null &&
                accountId != previousAccountId) {
              _replaceRouter();
            }
          },
        ),
        BlocListener<AuthenticationBloc, AuthenticationState>(
          listenWhen: (previous, current) {
            final previousCount = _accountSwitchFailureCount(previous);
            final currentCount = _accountSwitchFailureCount(current);
            return currentCount > 0 && currentCount != previousCount;
          },
          listener: (context, state) {
            if (state is! AuthenticationAuthenticated) return;
            final navigatorKey = _router.routerDelegate.navigatorKey;
            final navigatorContext = navigatorKey.currentContext;
            final overlay = navigatorKey.currentState?.overlay;
            if (navigatorContext == null ||
                !navigatorContext.mounted ||
                overlay == null) {
              return;
            }
            final fallbackMessage = switch (state.accountSwitchFailureReason) {
              AccountSwitchFailureReason.unavailable =>
                navigatorContext.l10n.accountSwitchUnavailableFailure,
              AccountSwitchFailureReason.generic ||
              null => navigatorContext.l10n.accountSwitchFailure,
            };
            final serverMessage = state.accountSwitchFailureMessage?.trim();
            showAppToast(
              navigatorContext,
              serverMessage != null && serverMessage.isNotEmpty
                  ? serverMessage
                  : fallbackMessage,
              overlay: overlay,
            );
          },
        ),
        BlocListener<AuthenticationBloc, AuthenticationState>(
          listenWhen: (previous, current) {
            final previousCount = _signOutFailureCount(previous);
            final currentCount = _signOutFailureCount(current);
            return currentCount > 0 && currentCount != previousCount;
          },
          listener: (context, state) {
            if (state is! AuthenticationAuthenticated) return;
            final navigatorKey = _router.routerDelegate.navigatorKey;
            final navigatorContext = navigatorKey.currentContext;
            final overlay = navigatorKey.currentState?.overlay;
            if (navigatorContext == null ||
                !navigatorContext.mounted ||
                overlay == null) {
              return;
            }
            showAppToast(
              navigatorContext,
              navigatorContext.l10n.signOutFailure,
              overlay: overlay,
            );
          },
        ),
      ],
      child: BlocBuilder<AppearanceCubit, AppearanceState>(
        builder: (context, state) {
          final settings = state.settings;
          return MaterialApp.router(
            debugShowCheckedModeBanner: false,
            onGenerateTitle: (context) => context.l10n.loginBrandLogoLabel,
            theme: AppTheme.light(appearance: settings),
            darkTheme: AppTheme.dark(appearance: settings),
            themeMode: _themeMode(settings.themeMode),
            builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
              value: Theme.of(context).appBarTheme.systemOverlayStyle!,
              child:
                  BlocSelector<AuthenticationBloc, AuthenticationState, bool>(
                    selector: _isLaunchReady,
                    builder: (context, isLaunchReady) => AppLaunchSplash(
                      isReady: isLaunchReady,
                      child: child ?? const SizedBox.shrink(),
                    ),
                  ),
            ),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: _router,
          );
        },
      ),
    );
  }
}

String? _activeAccountId(AuthenticationState state) {
  return switch (state) {
    AuthenticationAuthenticated(:final snapshot) => snapshot.activeAccount?.id,
    _ => null,
  };
}

int _accountSwitchFailureCount(AuthenticationState state) {
  return switch (state) {
    AuthenticationAuthenticated(:final accountSwitchFailureCount) =>
      accountSwitchFailureCount,
    _ => 0,
  };
}

int _signOutFailureCount(AuthenticationState state) {
  return switch (state) {
    AuthenticationAuthenticated(:final signOutFailureCount) =>
      signOutFailureCount,
    _ => 0,
  };
}

ThemeMode _themeMode(AppThemeMode mode) {
  return switch (mode) {
    AppThemeMode.system => ThemeMode.system,
    AppThemeMode.light => ThemeMode.light,
    AppThemeMode.dark => ThemeMode.dark,
  };
}

bool _isLaunchReady(AuthenticationState state) {
  return switch (state) {
    AuthenticationInitial() || AuthenticationLoadInProgress() => false,
    AuthenticationAuthenticated() ||
    AuthenticationUnauthenticated() ||
    AuthenticationRestoreFailure() => true,
  };
}
