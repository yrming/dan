import 'dart:async';

import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:dan/status/cubit/status_image_export_cubit.dart';
import 'package:dan/status/services/status_image_actions_service.dart';
import 'package:dan/status/widgets/status_image_renderer.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:status_repository/status_repository.dart' as status_repository;

/// Generates a status image, then saves or shares it with progress feedback.
Future<void> showStatusImageExport(
  BuildContext context, {
  required status_repository.Status status,
  required bool share,
  bool showSource = false,
  StatusImageRenderer renderer = const StatusImageRenderer(),
}) async {
  final actions = context.read<StatusImageActionsService>();
  final l10n = context.l10n;
  final screenSize = MediaQuery.sizeOf(context);
  final sharePositionOrigin = Rect.fromCenter(
    center: Offset(screenSize.width / 2, screenSize.height / 2),
    width: 1,
    height: 1,
  );
  // Capture the originating card's appearance synchronously before opening the
  // dialog so the post-frame export never reads a deactivated BuildContext.
  final render = renderer.prepare(
    context,
    status: status,
    showSource: showSource,
  );
  final result = await showDialog<StatusImageExportState>(
    context: context,
    barrierDismissible: false,
    builder: (_) => BlocProvider(
      create: (_) => StatusImageExportCubit(imageActions: actions),
      child: _StatusImageExportView(
        render: render,
        share: share,
        sharePositionOrigin: sharePositionOrigin,
      ),
    ),
  );
  if (!context.mounted) return;
  if (result == StatusImageExportState.failure) {
    showAppToast(context, l10n.statusImageViewerActionFailureLabel);
  } else if (result == StatusImageExportState.success && !share) {
    showAppToast(context, l10n.statusImageViewerSavedToGalleryLabel);
  }
}

class _StatusImageExportView extends StatefulWidget {
  const new({
    required this.render,
    required this.share,
    required this.sharePositionOrigin,
  });

  final Future<Uint8List> Function() render;
  final bool share;
  final Rect sharePositionOrigin;

  @override
  State<_StatusImageExportView> createState() => _StatusImageExportViewState();
}

class _StatusImageExportViewState extends State<_StatusImageExportView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        context.read<StatusImageExportCubit>().exportRequested(
          render: widget.render,
          share: widget.share,
          sharePositionOrigin: widget.sharePositionOrigin,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) =>
      BlocListener<StatusImageExportCubit, StatusImageExportState>(
        listener: (context, state) {
          if (state == StatusImageExportState.success ||
              state == StatusImageExportState.failure) {
            Navigator.of(context).pop(state);
          }
        },
        child: const PopScope(
          canPop: false,
          child: Center(child: CircularProgressIndicator()),
        ),
      );
}
