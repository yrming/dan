import 'dart:async';

import 'package:dan/app/navigation/navigation.dart';
import 'package:dan/app/theme/theme.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:dan/profile/cubit/follow_list_cubit.dart';
import 'package:dan/profile/widgets/follow_list_skeleton.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:user_repository/user_repository.dart';

/// Renders following or followers with incremental loading.
class FollowListView extends StatelessWidget {
  const new({required this.followers, this.personal = false, super.key});

  final bool followers;
  final bool personal;

  @override
  Widget build(BuildContext context) {
    return MultiBlocListener(
      listeners: [
        BlocListener<FollowListCubit, FollowListState>(
          listenWhen: (previous, current) =>
              !previous.loadMoreError && current.loadMoreError,
          listener: (context, state) => showAppFailureToast(
            context,
            message: state.requestFailureMessage,
          ),
        ),
        BlocListener<FollowListCubit, FollowListState>(
          listenWhen: (previous, current) =>
              previous.actionFailureCount != current.actionFailureCount,
          listener: (context, state) => _showFeedback(
            context,
            state.actionFailureMessage ?? context.l10n.followActionFailure,
          ),
        ),
        BlocListener<FollowListCubit, FollowListState>(
          listenWhen: (previous, current) =>
              previous.requestSentCount != current.requestSentCount,
          listener: (context, state) =>
              _showFeedback(context, context.l10n.followActionRequestSent),
        ),
      ],
      child: BlocBuilder<FollowListCubit, FollowListState>(
        builder: (context, state) {
          final l10n = context.l10n;
          if (state.loading) {
            return FollowListSkeleton(
              semanticLabel: l10n.followListLoadingLabel,
            );
          }
          if (state.error) {
            return AppRetryView(
              message: state.requestFailureMessage,
              onRetry: () => unawaited(context.read<FollowListCubit>().load()),
            );
          }
          if (state.users.isEmpty) {
            return AppEmptyView(
              semanticLabel: followers
                  ? l10n.followListFollowersEmpty
                  : l10n.followListFollowingEmpty,
            );
          }
          return NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              final cubit = context.read<FollowListCubit>();
              final current = cubit.state;
              final scrollingDown =
                  notification is ScrollUpdateNotification &&
                      (notification.scrollDelta ?? 0) > 0 ||
                  notification is OverscrollNotification &&
                      notification.overscroll > 0;
              if (notification.depth == 0 &&
                  scrollingDown &&
                  notification.metrics.extentAfter < 200 &&
                  (!current.loadMoreError ||
                      notification is ScrollUpdateNotification &&
                          notification.dragDetails != null ||
                      notification is OverscrollNotification &&
                          notification.dragDetails != null) &&
                  !current.loadingMore &&
                  current.hasMore) {
                unawaited(cubit.loadMore());
              }
              return false;
            },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverList.separated(
                  itemCount: state.users.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final user = state.users[index];
                    final name = user.name.isEmpty
                        ? user.screenName
                        : user.name;
                    return ListTile(
                      key: ValueKey(user.id),
                      contentPadding: const EdgeInsetsDirectional.symmetric(
                        horizontal: AppSpacing.md,
                      ),
                      horizontalTitleGap: AppSpacing.sm,
                      onTap: () => unawaited(
                        openUserProfileRoute(
                          context,
                          userId: user.id,
                          initialProfile: user,
                        ),
                      ),
                      leading: UserAvatar(
                        imageUrl: user.avatarUrl,
                        semanticLabel: name,
                        size: 40,
                        borderColor: context.appColors.divider,
                        borderWidth: 0.5,
                      ),
                      trailing: state.actions[user.id] == null
                          ? null
                          : FilledButton(
                              style: FilledButton.styleFrom(
                                minimumSize: Size(
                                  context.appSizing.scaled(
                                    _followListButtonWidth,
                                  ),
                                  context.appSizing.scaled(
                                    _followListButtonHeight,
                                  ),
                                ),
                                maximumSize: Size(
                                  context.appSizing.scaled(
                                    _followListButtonWidth,
                                  ),
                                  context.appSizing.scaled(
                                    _followListButtonHeight,
                                  ),
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: state.updatingIds.contains(user.id)
                                  ? null
                                  : () => _handleFollowAction(
                                      context,
                                      user,
                                      state.actions[user.id]!,
                                    ),
                              child: state.updatingIds.contains(user.id)
                                  ? SizedBox.square(
                                      dimension: context.appSizing.scaled(
                                        AppSpacing.md,
                                      ),
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        semanticsLabel:
                                            l10n.followActionLoading,
                                      ),
                                    )
                                  : Text(switch (state.actions[user.id]!) {
                                      FollowListAction.follow =>
                                        l10n.followActionFollow,
                                      FollowListAction.unfollow =>
                                        l10n.followActionUnfollow,
                                      FollowListAction.followBack =>
                                        l10n.followActionFollowBack,
                                    }),
                            ),
                      title: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        user.description?.trim() ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  },
                ),
                const SliverToBoxAdapter(child: Divider(height: 1)),
                if (state.loadingMore || state.loadMoreError || state.hasMore)
                  SliverToBoxAdapter(
                    child: state.loadingMore
                        ? FollowListSkeleton(
                            semanticLabel: l10n.followListLoadingMoreLabel,
                            itemCount: 1,
                            shrinkWrap: true,
                          )
                        : Padding(
                            padding: const EdgeInsetsDirectional.all(16),
                            child: Center(
                              child: Text(
                                l10n.followListPullUpLabel,
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showFeedback(BuildContext context, String message) {
    showAppToast(context, message);
  }

  void _handleFollowAction(
    BuildContext context,
    UserProfile user,
    FollowListAction action,
  ) {
    final cubit = context.read<FollowListCubit>();
    if (action != FollowListAction.unfollow) {
      unawaited(cubit.toggleFollowing(user.id));
      return;
    }
    final displayName = user.name.isEmpty ? user.screenName : user.name;
    unawaited(
      showAppAlertDialog(
        context,
        title: context.l10n.followActionUnfollowDialogTitle(displayName),
        content: context.l10n.confirmationDialogContent,
        cancelAction: AppDialogAction(
          label: context.l10n.signOutDialogCancelLabel,
          color: context.appColors.textBase,
          onPressed: () {},
        ),
        confirmAction: AppDialogAction(
          label: context.l10n.followActionUnfollow,
          color: context.appColors.destructiveAction,
          onPressed: () => unawaited(cubit.toggleFollowing(user.id)),
        ),
      ),
    );
  }
}

const _followListButtonWidth = 80.0;
const _followListButtonHeight = 34.0;
