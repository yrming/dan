import 'package:dan/app/navigation/routes.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:user_repository/user_repository.dart';

/// Pushes [userId] onto the current navigation stack.
///
/// Pass [initialProfile] when the calling screen already has user summary data
/// so the profile page can render immediately before refreshing from the API.
Future<void> openUserProfileRoute(
  BuildContext context, {
  required String userId,
  UserProfile? initialProfile,
}) async {
  await context.pushNamed<void>(
    AppRouteName.userProfile,
    pathParameters: {'userId': userId},
    queryParameters: const {'presentation': 'pushed'},
    extra: initialProfile,
  );
}
