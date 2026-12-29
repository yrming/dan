import 'dart:async';

import 'package:dan/app/theme/theme.dart';
import 'package:dan/app/view/app_subpage_app_bar.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/drafts/cubit/drafts_cubit.dart';
import 'package:dan/drafts/cubit/drafts_state.dart';
import 'package:dan/drafts/widgets/draft_list_item.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remixicon/remixicon.dart';

/// Renders the drafts list with selection and action-sheet deletion.
class DraftsView extends StatelessWidget {
  /// Creates a drafts view.
  const new({
    required this.authorName,
    required this.photoProviderBuilder,
    this.avatarUrl,
    this.onSelectDraft,
    this.now,
    super.key,
  });

  /// Display name shown on each draft row.
  final String authorName;

  /// Resolves an [ImageProvider] for a persisted attachment path.
  final DraftPhotoProviderBuilder photoProviderBuilder;

  /// Avatar URL shown on each draft row.
  final String? avatarUrl;

  /// Optional override invoked when a draft is selected; defaults to popping
  /// the route with the chosen draft identifier.
  final ValueChanged<String>? onSelectDraft;

  /// Optional reference clock for deterministic timestamp formatting in tests.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return BlocListener<DraftsCubit, DraftsState>(
      listenWhen: (previous, current) =>
          previous.deleteFailureCount != current.deleteFailureCount,
      listener: (context, state) {
        showAppToast(context, l10n.draftsDeleteFailure);
      },
      child: Scaffold(
        key: const Key('drafts-page'),
        appBar: AppSubpageAppBar(title: l10n.draftsPageTitle),
        body: SafeArea(
          top: false,
          child: BlocBuilder<DraftsCubit, DraftsState>(
            builder: (context, state) {
              return switch (state.status) {
                DraftsStatus.initial || DraftsStatus.loading => const Center(
                  child: CircularProgressIndicator(),
                ),
                DraftsStatus.failure => AppRetryView(
                  message: l10n.draftsLoadFailure,
                  onRetry: () => unawaited(context.read<DraftsCubit>().load()),
                ),
                DraftsStatus.success when state.drafts.isEmpty => AppEmptyView(
                  message: l10n.draftsEmptyMessage,
                ),
                DraftsStatus.success => ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: state.drafts.length,
                  itemBuilder: (context, index) {
                    final draft = state.drafts[index];
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        DraftListItem(
                          draft: draft,
                          authorName: authorName,
                          avatarUrl: avatarUrl,
                          isDeleting: state.deletingIds.contains(draft.id),
                          photoProviderBuilder: photoProviderBuilder,
                          now: now,
                          onTap: () {
                            final handler = onSelectDraft;
                            if (handler != null) {
                              handler(draft.id);
                            } else {
                              context.pop<String>(draft.id);
                            }
                          },
                          onActionTap: () =>
                              unawaited(_showDraftActions(context, draft.id)),
                        ),
                        const Divider(height: 1),
                      ],
                    );
                  },
                ),
              };
            },
          ),
        ),
      ),
    );
  }

  Future<void> _showDraftActions(BuildContext context, String draftId) {
    final l10n = context.l10n;
    return showAppActionSheet(
      context,
      sheetKey: const Key('draft-action-sheet'),
      groups: [
        AppActionSheetGroup(
          key: const Key('draft-delete-group'),
          children: [
            AppActionSheetItem(
              key: const Key('draft-delete-action'),
              label: l10n.draftsDeleteLabel,
              icon: RemixIcons.delete_bin_7_line,
              foregroundColor: context.appColors.destructiveAction,
              onPressed: () => unawaited(_confirmDelete(context, draftId)),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _confirmDelete(BuildContext context, String draftId) {
    final l10n = context.l10n;
    final cubit = context.read<DraftsCubit>();
    return showAppAlertDialog(
      context,
      title: l10n.draftsDeleteConfirmTitle,
      content: l10n.draftsDeleteConfirmMessage,
      cancelAction: AppDialogAction(
        label: l10n.draftsDeleteCancelAction,
        color: context.appColors.textBase,
        onPressed: () {},
      ),
      confirmAction: AppDialogAction(
        label: l10n.draftsDeleteConfirmAction,
        color: context.appColors.destructiveAction,
        onSubmit: () => cubit.deleteDraft(draftId),
        onPressed: () {},
      ),
    );
  }
}
