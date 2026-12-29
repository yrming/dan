import 'dart:async';
import 'dart:io';

import 'package:authentication_repository/authentication_repository.dart';
import 'package:dan/authentication/authentication.dart';
import 'package:dan/drafts/cubit/drafts_cubit.dart';
import 'package:dan/drafts/view/drafts_view.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:status_repository/status_repository.dart';

/// Route page displaying saved drafts for the active account.
class DraftsPage extends StatelessWidget {
  /// Creates a drafts page.
  const new({super.key});

  static ImageProvider<Object> _filePhotoProvider(String path) =>
      FileImage(File(path));

  @override
  Widget build(BuildContext context) {
    final account = context.select<AuthenticationBloc, AuthenticatedAccount?>(
      (bloc) => switch (bloc.state) {
        AuthenticationAuthenticated(:final snapshot) => snapshot.activeAccount,
        _ => null,
      },
    );
    final authorName = account == null
        ? context.l10n.statusUnknownAuthor
        : account.name.isEmpty
        ? account.screenName
        : account.name;

    return BlocProvider(
      key: ValueKey(account?.id),
      create: (context) {
        final cubit = DraftsCubit(
          draftRepository: context.read<StatusDraftRepository>(),
          accountId: account?.id,
        );
        unawaited(cubit.load());
        return cubit;
      },
      child: DraftsView(
        authorName: authorName,
        avatarUrl: account?.avatarUrl,
        photoProviderBuilder: _filePhotoProvider,
      ),
    );
  }
}
