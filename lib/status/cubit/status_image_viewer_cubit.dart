import 'dart:ui' show Rect;

import 'package:bloc/bloc.dart';
import 'package:dan/status/services/status_image_actions_service.dart';
import 'package:equatable/equatable.dart';

part 'status_image_viewer_state.dart';

/// Performs share and gallery-save actions for the viewed status image.
class StatusImageViewerCubit extends Cubit<StatusImageViewerState> {
  /// Creates a status image viewer cubit.
  new({required this._imageActionsService})
    : super(const StatusImageViewerState());

  final StatusImageActionsService _imageActionsService;
  bool _isSharing = false;

  /// Shares the viewed image through the system share sheet.
  Future<void> shareRequested(
    String imageUrl, {
    Rect? sharePositionOrigin,
  }) async {
    if (_shouldIgnoreRequest(imageUrl)) return;

    _isSharing = true;
    if (state.action == StatusImageViewerAction.share &&
        state.status == StatusImageViewerActionStatus.failure) {
      emit(const StatusImageViewerState());
    }

    try {
      await _imageActionsService.share(
        imageUrl,
        sharePositionOrigin: sharePositionOrigin,
      );
    } on Object {
      if (isClosed) return;
      emit(
        state.copyWith(
          action: StatusImageViewerAction.share,
          status: StatusImageViewerActionStatus.failure,
        ),
      );
    } finally {
      _isSharing = false;
    }
  }

  /// Saves the viewed image into the device photo gallery.
  Future<void> saveToGalleryRequested(String imageUrl) async {
    if (_shouldIgnoreRequest(imageUrl)) return;

    emit(
      state.copyWith(
        action: StatusImageViewerAction.save,
        status: StatusImageViewerActionStatus.inProgress,
      ),
    );
    try {
      await _imageActionsService.saveToGallery(imageUrl);
      if (isClosed) return;
      emit(
        state.copyWith(
          action: StatusImageViewerAction.save,
          status: StatusImageViewerActionStatus.success,
        ),
      );
    } on Object {
      if (isClosed) return;
      emit(
        state.copyWith(
          action: StatusImageViewerAction.save,
          status: StatusImageViewerActionStatus.failure,
        ),
      );
    }
  }

  /// Removes any cached disk entry for [imageUrl] before retrying a load.
  Future<void> evictCachedImage(String imageUrl) async {
    if (imageUrl.trim().isEmpty) return;
    try {
      await _imageActionsService.evictCachedImage(imageUrl);
    } on Object {
      // Best-effort disk cache cleanup before retry or fallback.
    }
  }

  /// Ignores blank URLs and requests while another action is still running.
  bool _shouldIgnoreRequest(String imageUrl) {
    return imageUrl.trim().isEmpty || state.isBusy || _isSharing;
  }
}
