import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:bloc/bloc.dart';
import 'package:dan/status/services/status_image_actions_service.dart';

/// Lifecycle of generating and saving or sharing a status card.
enum StatusImageExportState { initial, inProgress, success, failure }

/// Coordinates a rendered status PNG with platform image actions.
class StatusImageExportCubit extends Cubit<StatusImageExportState> {
  /// Creates an export cubit with the platform image actions dependency.
  new({required this._imageActions}) : super(StatusImageExportState.initial);

  final StatusImageActionsService _imageActions;

  /// Renders once and performs the requested action, ignoring duplicate taps.
  Future<void> exportRequested({
    required Future<Uint8List> Function() render,
    required bool share,
    Rect? sharePositionOrigin,
  }) async {
    if (state == StatusImageExportState.inProgress || isClosed) return;
    emit(StatusImageExportState.inProgress);
    try {
      final bytes = await render();
      if (isClosed) return;
      if (bytes.isEmpty) throw const FormatException('Empty status image.');
      if (share) {
        await _imageActions.sharePng(
          bytes,
          sharePositionOrigin: sharePositionOrigin,
        );
      } else {
        await _imageActions.savePngToGallery(bytes);
      }
      if (!isClosed) emit(StatusImageExportState.success);
    } on Object {
      if (!isClosed) emit(StatusImageExportState.failure);
    }
  }
}
