import 'dart:async';
import 'dart:developer';

import 'package:authentication_repository/authentication_repository.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dan/app/navigation/routes.dart';
import 'package:dan/app/view/app_shell.dart';
import 'package:dan/authentication/authentication.dart';
import 'package:dan/blacklist/blacklist.dart';
import 'package:dan/browse/browse.dart';
import 'package:dan/direct_messages/direct_messages.dart';
import 'package:dan/drafts/drafts.dart';
import 'package:dan/favorites/favorites.dart';
import 'package:dan/home/home.dart';
import 'package:dan/login/login.dart';
import 'package:dan/mentions/mentions.dart';
import 'package:dan/profile/profile.dart';
import 'package:dan/search/search.dart';
import 'package:dan/settings/settings.dart';
import 'package:dan/status/status.dart';
import 'package:dan/user_photos/user_photos.dart';
import 'package:dan/user_statuses/user_statuses.dart';
import 'package:dan/video_gif/video_gif.dart';
import 'package:direct_message_repository/direct_message_repository.dart'
    as conversation_repository;
import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show Durations, Easing;
import 'package:status_repository/status_repository.dart' as status_repository;
import 'package:user_repository/user_repository.dart';

/// Creates the application router.
GoRouter createAppRouter(
  AuthenticationBloc authenticationBloc, {
  Listenable? refreshListenable,
}) {
  return GoRouter(
    initialLocation: AppRoutePath.home,
    refreshListenable:
        refreshListenable ?? GoRouterRefreshStream(authenticationBloc.stream),
    redirect: (context, state) {
      final authenticationState = authenticationBloc.state;
      final path = state.uri.path;

      final isLoadingRoute = path == AppRoutePath.loading;
      final isLoginRoute = path == AppRoutePath.login;
      final isPublicLegalRoute =
          path == AppRoutePath.publicUserAgreement ||
          path == AppRoutePath.publicPrivacyPolicy;
      final isFailureRoute = path == AppRoutePath.authenticationFailure;

      return switch (authenticationState) {
        AuthenticationInitial() || AuthenticationLoadInProgress() =>
          isLoadingRoute ? null : AppRoutePath.loading,
        AuthenticationRestoreFailure() =>
          isFailureRoute ? null : AppRoutePath.authenticationFailure,
        AuthenticationUnauthenticated() =>
          isLoginRoute || isPublicLegalRoute ? null : AppRoutePath.login,
        AuthenticationAuthenticated() =>
          isLoadingRoute || isLoginRoute || isFailureRoute
              ? AppRoutePath.home
              : null,
      };
    },
    routes: [
      GoRoute(path: '/', redirect: (_, _) => AppRoutePath.home),
      GoRoute(
        name: AppRouteName.loading,
        path: AppRoutePath.loading,
        pageBuilder: (context, state) => _buildNoTransitionPage(
          state,
          _buildLoggedPage(
            routeName: AppRouteName.loading,
            state: state,
            child: const AuthenticationLoadingPage(),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.login,
        path: AppRoutePath.login,
        pageBuilder: (context, state) => _buildNoTransitionPage(
          state,
          _buildLoggedPage(
            routeName: AppRouteName.login,
            state: state,
            child: const LoginPage(),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.publicUserAgreement,
        path: AppRoutePath.publicUserAgreement,
        pageBuilder: (context, state) =>
            _buildCupertinoPage(state, const LegalDocumentPage()),
      ),
      GoRoute(
        name: AppRouteName.publicPrivacyPolicy,
        path: AppRoutePath.publicPrivacyPolicy,
        pageBuilder: (context, state) => _buildCupertinoPage(
          state,
          const LegalDocumentPage(privacyPolicy: true),
        ),
      ),
      GoRoute(
        name: AppRouteName.authenticationFailure,
        path: AppRoutePath.authenticationFailure,
        pageBuilder: (context, state) => _buildNoTransitionPage(
          state,
          _buildLoggedPage(
            routeName: AppRouteName.authenticationFailure,
            state: state,
            child: const AuthenticationFailurePage(),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.statusComposer,
        path: AppRoutePath.statusComposer,
        pageBuilder: (context, state) => _FullscreenCupertinoPage(
          key: state.pageKey,
          child: _buildLoggedPage(
            routeName: AppRouteName.statusComposer,
            state: state,
            child: StatusComposerPage(
              mode: switch (state.uri.queryParameters['mode']) {
                'reply' => StatusComposerMode.reply,
                'repost' => StatusComposerMode.repost,
                _ => StatusComposerMode.compose,
              },
              sourceStatusId: state.uri.queryParameters['sourceStatusId'],
              sourceAuthor: state.uri.queryParameters['sourceAuthor'],
              sourceText: state.uri.queryParameters['sourceText'],
              sourcePhotoUrl: state.uri.queryParameters['sourcePhotoUrl'],
            ),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.drafts,
        path: AppRoutePath.drafts,
        pageBuilder: (context, state) => CupertinoPage<String?>(
          key: state.pageKey,
          child: _buildLoggedPage(
            routeName: AppRouteName.drafts,
            state: state,
            child: const DraftsPage(),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.videoGifEditor,
        path: AppRoutePath.videoGifEditor,
        pageBuilder: (context, state) => CupertinoPage<StatusComposerPhoto?>(
          key: state.pageKey,
          fullscreenDialog: true,
          child: _buildLoggedPage(
            routeName: AppRouteName.videoGifEditor,
            state: state,
            child: VideoGifEditorPage(
              videoPath: state.uri.queryParameters['path'] ?? '',
            ),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.statusDetail,
        path: AppRoutePath.statusDetail,
        pageBuilder: (context, state) => _buildCupertinoPage(
          state,
          _buildLoggedPage(
            routeName: AppRouteName.statusDetail,
            state: state,
            child: StatusDetailPage(
              userId: state.pathParameters['userId']!,
              statusId: state.pathParameters['statusId']!,
              initialStatus: switch (state.extra) {
                final status_repository.Status status
                    when status.id == state.pathParameters['statusId'] =>
                  status,
                _ => null,
              },
            ),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.statusImageViewer,
        path: AppRoutePath.statusImageViewer,
        pageBuilder: (context, state) => _buildImageViewerPage(
          state,
          _buildLoggedPage(
            routeName: AppRouteName.statusImageViewer,
            state: state,
            child: StatusImageViewerPage(
              imageUrl: state.uri.queryParameters['url'] ?? '',
              previewImageUrl: state.uri.queryParameters['previewUrl'],
              fallbackImageUrls: switch (state.extra) {
                final status_repository.StatusPhotoUrls photo =>
                  photo.fallbackChain,
                _ => const [],
              },
              heroTag: state.uri.queryParameters['heroTag'] ?? '',
              semanticLabel: state.uri.queryParameters['semanticLabel'],
              userId: state.uri.queryParameters['userId'],
              statusId: state.uri.queryParameters['statusId'],
              gallery: switch (state.extra) {
                final StatusImageGallery gallery => gallery,
                _ => null,
              },
              initialStatus: switch (state.extra) {
                final StatusImageGallery gallery => gallery.statusFor(
                  state.uri.queryParameters['statusId'],
                ),
                final status_repository.Status status
                    when status.id == state.uri.queryParameters['statusId'] =>
                  status,
                _ => null,
              },
            ),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.search,
        path: AppRoutePath.search,
        pageBuilder: (context, state) => _buildCupertinoPage(
          state,
          _buildLoggedPage(
            routeName: AppRouteName.search,
            state: state,
            child: SearchPage(
              initialQuery: state.uri.queryParameters['query'],
              initialScope: switch (state.uri.queryParameters['scope']) {
                'mine' => SearchScope.mine,
                'his' => SearchScope.his,
                'hers' => SearchScope.hers,
                'theirs' => SearchScope.theirs,
                _ => SearchScope.all,
              },
              userId: state.uri.queryParameters['userId'],
            ),
          ),
        ),
      ),
      StatefulShellRoute.indexedStack(
        pageBuilder: (context, state, navigationShell) {
          final activeAccount = _activeAccount(authenticationBloc.state);
          if (activeAccount == null) {
            return _buildNoTransitionPage(state, const SizedBox.shrink());
          }
          final activeAccountId = activeAccount.id;
          return _AppShellPage(
            key: ValueKey((state.pageKey, activeAccountId)),
            child: AppShell(
              key: ValueKey(activeAccountId),
              navigationShell: navigationShell,
              activeUserId: activeAccountId,
              showBottomNavigationBar: _isTabRoot(path: state.uri.path),
            ),
          );
        },
        branches: [
          StatefulShellBranch(
            initialLocation: AppRoutePath.home,
            routes: [
              GoRoute(
                name: AppRouteName.home,
                path: AppRoutePath.home,
                pageBuilder: (context, state) => _buildNoTransitionPage(
                  state,
                  _buildLoggedPage(
                    routeName: AppRouteName.home,
                    state: state,
                    child: const HomePage(),
                  ),
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            initialLocation: AppRoutePath.mentions,
            routes: [
              GoRoute(
                name: AppRouteName.mentions,
                path: AppRoutePath.mentions,
                pageBuilder: (context, state) => _buildNoTransitionPage(
                  state,
                  _buildLoggedPage(
                    routeName: AppRouteName.mentions,
                    state: state,
                    child: const MentionsPage(),
                  ),
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            initialLocation: AppRoutePath.browse,
            routes: [
              GoRoute(
                name: AppRouteName.browse,
                path: AppRoutePath.browse,
                pageBuilder: (context, state) => _buildNoTransitionPage(
                  state,
                  _buildLoggedPage(
                    routeName: AppRouteName.browse,
                    state: state,
                    child: const BrowsePage(),
                  ),
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            initialLocation: AppRoutePath.mine,
            routes: [
              GoRoute(
                name: AppRouteName.mine,
                path: AppRoutePath.mine,
                pageBuilder: (context, state) {
                  final activeAccount = _activeAccount(
                    authenticationBloc.state,
                  );
                  if (activeAccount == null) {
                    return _buildNoTransitionPage(
                      state,
                      const SizedBox.shrink(),
                    );
                  }
                  return _buildNoTransitionPage(
                    state,
                    _buildLoggedPage(
                      routeName: AppRouteName.mine,
                      state: state,
                      child: MinePage(activeAccount: activeAccount),
                    ),
                  );
                },
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        name: AppRouteName.favorites,
        path: AppRoutePath.favorites,
        pageBuilder: (context, state) => _buildCupertinoPage(
          state,
          _buildLoggedPage(
            routeName: AppRouteName.favorites,
            state: state,
            child: FavoritesPage(
              userId: state.pathParameters['userId']!,
              profileItemCount: int.tryParse(
                state.uri.queryParameters['profileItemCount'] ?? '',
              ),
            ),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.userStatuses,
        path: AppRoutePath.userStatuses,
        pageBuilder: (context, state) => _buildCupertinoPage(
          state,
          _buildLoggedPage(
            routeName: AppRouteName.userStatuses,
            state: state,
            child: UserStatusesPage(
              userId: state.pathParameters['userId']!,
              profileItemCount: int.tryParse(
                state.uri.queryParameters['profileItemCount'] ?? '',
              ),
            ),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.userPhotos,
        path: AppRoutePath.userPhotos,
        pageBuilder: (context, state) => _buildCupertinoPage(
          state,
          _buildLoggedPage(
            routeName: AppRouteName.userPhotos,
            state: state,
            child: UserPhotosPage(
              userId: state.pathParameters['userId']!,
              profileItemCount: int.tryParse(
                state.uri.queryParameters['profileItemCount'] ?? '',
              ),
            ),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.following,
        path: AppRoutePath.following,
        pageBuilder: (context, state) => _buildCupertinoPage(
          state,
          _buildLoggedPage(
            routeName: AppRouteName.following,
            state: state,
            child: FollowListPage(
              userId: state.pathParameters['userId']!,
              followers: false,
            ),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.followers,
        path: AppRoutePath.followers,
        pageBuilder: (context, state) => _buildCupertinoPage(
          state,
          _buildLoggedPage(
            routeName: AppRouteName.followers,
            state: state,
            child: FollowListPage(
              userId: state.pathParameters['userId']!,
              followers: true,
            ),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.blacklist,
        path: AppRoutePath.blacklist,
        pageBuilder: (context, state) => _buildCupertinoPage(
          state,
          _buildLoggedPage(
            routeName: AppRouteName.blacklist,
            state: state,
            child: const BlacklistPage(),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.followRequests,
        path: AppRoutePath.followRequests,
        pageBuilder: (context, state) => _buildCupertinoPage(
          state,
          _buildLoggedPage(
            routeName: AppRouteName.followRequests,
            state: state,
            child: const FollowRequestsPage(),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.directMessageList,
        path: AppRoutePath.directMessageList,
        pageBuilder: (context, state) => _buildCupertinoPage(
          state,
          _buildLoggedPage(
            routeName: AppRouteName.directMessageList,
            state: state,
            child: const ConversationListPage(),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.directMessageConversation,
        path: AppRoutePath.directMessageConversation,
        pageBuilder: (context, state) => _buildCupertinoPage(
          state,
          _buildLoggedPage(
            routeName: AppRouteName.directMessageConversation,
            state: state,
            child: ConversationPage(
              userId: state.pathParameters['userId']!,
              activeAccountId: _activeAccount(authenticationBloc.state)?.id,
              initialPeerScreenName: state.uri.queryParameters['screenName'],
              conversation: switch (state.extra) {
                final conversation_repository.DirectMessageConversation
                    conversation
                    when conversation.otherUserId ==
                        state.pathParameters['userId'] =>
                  conversation,
                _ => null,
              },
            ),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.userProfile,
        path: AppRoutePath.userProfile,
        redirect: (context, state) {
          final isPushed =
              state.uri.queryParameters['presentation'] == 'pushed';
          final isActiveAccount =
              state.pathParameters['userId'] ==
              _activeAccount(authenticationBloc.state)?.id;
          final isProfileRoot = state.uri.pathSegments.length == 1;
          return isActiveAccount && !isPushed && isProfileRoot
              ? AppRoutePath.mine
              : null;
        },
        pageBuilder: (context, state) => _buildCupertinoPage(
          state,
          _buildLoggedPage(
            routeName: AppRouteName.userProfile,
            state: state,
            child: UserProfilePage(
              userId: state.pathParameters['userId']!,
              activeAccount: _activeAccount(authenticationBloc.state),
              initialProfile: switch (state.extra) {
                final UserProfile profile
                    when profile.id == state.pathParameters['userId'] =>
                  profile,
                _ => null,
              },
            ),
          ),
        ),
        routes: [
          GoRoute(
            name: AppRouteName.settings,
            path: AppRoutePath.settings,
            pageBuilder: (context, state) => _buildCupertinoPage(
              state,
              _buildLoggedPage(
                routeName: AppRouteName.settings,
                state: state,
                child: const SettingsPage(),
              ),
            ),
            routes: [
              GoRoute(
                name: AppRouteName.about,
                path: AppRoutePath.about,
                pageBuilder: (context, state) =>
                    _buildCupertinoPage(state, const AboutPage()),
                routes: [
                  GoRoute(
                    name: AppRouteName.aboutStory,
                    path: AppRoutePath.aboutStory,
                    pageBuilder: (context, state) =>
                        _buildCupertinoPage(state, const AboutStoryPage()),
                  ),
                  GoRoute(
                    name: AppRouteName.userAgreement,
                    path: AppRoutePath.userAgreement,
                    pageBuilder: (context, state) =>
                        _buildCupertinoPage(state, const LegalDocumentPage()),
                  ),
                  GoRoute(
                    name: AppRouteName.privacyPolicy,
                    path: AppRoutePath.privacyPolicy,
                    pageBuilder: (context, state) => _buildCupertinoPage(
                      state,
                      const LegalDocumentPage(privacyPolicy: true),
                    ),
                  ),
                ],
              ),
              GoRoute(
                name: AppRouteName.fontSize,
                path: AppRoutePath.fontSize,
                pageBuilder: (context, state) => _buildCupertinoPage(
                  state,
                  _buildLoggedPage(
                    routeName: AppRouteName.fontSize,
                    state: state,
                    child: const FontSizePage(),
                  ),
                ),
              ),
              GoRoute(
                name: AppRouteName.addAccount,
                path: AppRoutePath.addAccount,
                pageBuilder: (context, state) => _FullscreenCupertinoPage(
                  key: state.pageKey,
                  child: _buildLoggedPage(
                    routeName: AppRouteName.addAccount,
                    state: state,
                    child: const AddAccountPage(),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

AuthenticatedAccount? _activeAccount(AuthenticationState state) {
  return switch (state) {
    AuthenticationAuthenticated(:final snapshot) => snapshot.activeAccount,
    _ => null,
  };
}

bool _isTabRoot({required String path}) {
  return path == AppRoutePath.home ||
      path == AppRoutePath.mentions ||
      path == AppRoutePath.browse ||
      path == AppRoutePath.mine;
}

Widget _buildLoggedPage({
  required String routeName,
  required GoRouterState state,
  required Widget child,
}) {
  if (!kDebugMode) return child;
  return _PageEntryLogger(
    routeName: routeName,
    location: state.uri.path,
    child: child,
  );
}

Page<void> _buildNoTransitionPage(GoRouterState state, Widget child) {
  return NoTransitionPage<void>(key: state.pageKey, child: child);
}

Page<void> _buildCupertinoPage(GoRouterState state, Widget child) {
  return CupertinoPage<void>(key: state.pageKey, child: child);
}

/// Fullscreen Cupertino modal page backed by [CupertinoPageRoute] so a
/// standard Cupertino subpage pushed above it keeps native linear parallax
/// during iOS edge-swipe dismissal.
///
/// Flutter's default `CupertinoPage` creates `_PageBasedCupertinoPageRoute`,
/// which returns `null` from `delegatedTransition` when `fullscreenDialog` is
/// `true`. That causes `ModalRoute` to adopt
/// `CupertinoPageTransition.delegatedTransition` from a non-fullscreen child
/// Cupertino route—ignoring `linearTransition` and swapping the transition
/// tree on dismissal. Using [CupertinoPageRoute] directly matches the child's
/// `delegatedTransition`, so `CupertinoFullscreenDialogTransition` drives its
/// own smooth linear secondary parallax while routes beneath still ignore the
/// modal because `fullscreenDialog` is `true`.
class _FullscreenCupertinoPage extends CupertinoPage<void> {
  const new({required super.child, super.key}) : super(fullscreenDialog: true);

  @override
  Route<void> createRoute(BuildContext context) {
    return CupertinoPageRoute<void>(
      settings: this,
      title: title,
      maintainState: maintainState,
      fullscreenDialog: fullscreenDialog,
      allowSnapshotting: allowSnapshotting,
      builder: (_) => child,
    );
  }
}

/// Tab-shell page that enters/exits immediately (no push-in transition from
/// loading/login) while keeping [CupertinoRouteTransitionMixin] so subpages
/// pushed on top still get native iOS parallax and interactive swipe-back.
class _AppShellPage extends CupertinoPage<void> {
  const new({required super.child, super.key});

  @override
  Route<void> createRoute(BuildContext context) {
    return _AppShellPageRoute(page: this);
  }
}

class _AppShellPageRoute extends CupertinoPageRoute<void> {
  new({required _AppShellPage page})
    : super(
        settings: page,
        title: page.title,
        maintainState: page.maintainState,
        fullscreenDialog: page.fullscreenDialog,
        allowSnapshotting: page.allowSnapshotting,
        builder: (_) => page.child,
      );

  _AppShellPage get _page => settings as _AppShellPage;

  @override
  Widget buildContent(BuildContext context) => _page.child;

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  String get debugLabel => '${super.debugLabel}(${_page.name})';
}

Page<void> _buildImageViewerPage(GoRouterState state, Widget child) {
  return _ImageViewerPage(key: state.pageKey, child: child);
}

class _ImageViewerPage extends Page<void> {
  const new({required this.child, super.key});

  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) {
    return _ImageViewerPageRoute(this);
  }
}

class _ImageViewerPageRoute extends PageRoute<void> {
  new(_ImageViewerPage page) : super(settings: page);

  _ImageViewerPage get _page => settings as _ImageViewerPage;

  @override
  bool get barrierDismissible => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get fullscreenDialog => false;

  @override
  bool get maintainState => true;

  @override
  bool get opaque => false;

  @override
  Duration get transitionDuration => Durations.medium2;

  @override
  Duration get reverseTransitionDuration => Durations.medium2;

  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      child: _page.child,
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return FadeTransition(
      opacity: animation.drive(CurveTween(curve: Easing.standard)),
      child: child,
    );
  }
}

class _PageEntryLogger extends StatefulWidget {
  const new({
    required this.routeName,
    required this.location,
    required this.child,
  });

  final String routeName;
  final String location;
  final Widget child;

  @override
  State<_PageEntryLogger> createState() => _PageEntryLoggerState();
}

class _PageEntryLoggerState extends State<_PageEntryLogger> {
  @override
  void initState() {
    super.initState();
    if (kDebugMode) {
      log(
        'enter page: ${widget.routeName} (${widget.location})',
        name: 'navigation',
      );
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Refreshes [GoRouter] when the authentication stream emits.
class GoRouterRefreshStream extends ChangeNotifier {
  /// Creates a router refresh notifier.
  new(Stream<dynamic> stream) {
    notifyListeners();
    _subscription = stream.asBroadcastStream().listen((_) => notifyListeners());
  }

  late final StreamSubscription<dynamic> _subscription;

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    super.dispose();
  }
}
