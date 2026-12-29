import 'package:bloc/bloc.dart';
import 'package:characters/characters.dart';
import 'package:dan/status/models/status_composer_photo.dart';
import 'package:dan/status/services/status_photo_picker.dart';
import 'package:dan/status/services/status_video_picker.dart';
import 'package:equatable/equatable.dart';
import 'package:status_repository/status_repository.dart';

part 'status_composer_state.dart';

/// Coordinates composing and publishing a new status.
class StatusComposerCubit extends Cubit<StatusComposerState> {
  /// Creates a status composer cubit.
  factory({
    required StatusRepository statusRepository,
    required StatusPhotoPicker photoPicker,
    StatusVideoPicker? videoPicker,
    String initialContent = '',
    StatusDraftRepository? draftRepository,
    String? accountId,
    String? inReplyToStatusId,
    String? repostStatusId,
  }) {
    return StatusComposerCubit._(
      statusRepository,
      photoPicker,
      videoPicker,
      initialContent,
      inReplyToStatusId,
      repostStatusId,
      draftRepository,
      accountId,
    );
  }

  new _(
    this._statusRepository,
    this._photoPicker,
    this._videoPicker,
    String initialContent,
    this._inReplyToStatusId,
    this._repostStatusId,
    this._draftRepository,
    this._accountId,
  ) : super(StatusComposerState(content: initialContent));

  final StatusRepository _statusRepository;
  final StatusPhotoPicker _photoPicker;
  final StatusVideoPicker? _videoPicker;
  final String? _inReplyToStatusId;
  final String? _repostStatusId;
  final StatusDraftRepository? _draftRepository;
  final String? _accountId;

  bool get _supportsDraft =>
      _draftRepository != null &&
      _accountId != null &&
      _inReplyToStatusId == null &&
      _repostStatusId == null;

  /// Refreshes the count of saved drafts for the active account.
  ///
  /// Also detaches [StatusComposerState.editingDraftId] if the draft currently
  /// open in the editor was deleted while visiting the drafts box.
  Future<void> loadDraftCount() async {
    if (!_supportsDraft) return;
    try {
      final drafts = await _draftRepository!.list(_accountId!);
      if (isClosed) return;
      final editingId = state.editingDraftId;
      final stillExists =
          editingId != null && drafts.any((draft) => draft.id == editingId);
      if (editingId != null && !stillExists) {
        emit(
          state.copyWith(
            draftCount: drafts.length,
            editingDraftId: null,
            savedContent: '',
            clearSavedPhoto: true,
          ),
        );
      } else {
        emit(state.copyWith(draftCount: drafts.length));
      }
    } on Object catch (error, stackTrace) {
      if (isClosed) return;
      addError(error, stackTrace);
    }
  }

  /// Loads a specific draft from the drafts box into the composer.
  Future<void> loadDraft(String draftId) async {
    if (!_supportsDraft || state.isBusy) return;
    emit(state.copyWith(draftStatus: StatusDraftStatus.loading));
    try {
      final draft = await _draftRepository!.load(_accountId!, draftId);
      if (isClosed) return;
      if (draft == null) {
        emit(state.copyWith(draftStatus: StatusDraftStatus.failure));
        return;
      }
      final photo = draft.photoBytes == null
          ? null
          : StatusComposerPhoto(
              path: draft.photoPath!,
              bytes: draft.photoBytes!,
            );
      emit(
        state.copyWith(
          content: draft.content,
          savedContent: draft.content,
          photo: photo,
          clearPhoto: photo == null,
          savedPhoto: photo,
          clearSavedPhoto: photo == null,
          editingDraftId: draft.id,
          draftStatus: StatusDraftStatus.restored,
          submissionStatus: StatusComposerSubmissionStatus.initial,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed) return;
      addError(error, stackTrace);
      emit(state.copyWith(draftStatus: StatusDraftStatus.failure));
    }
  }

  /// Saves the current composer content as a new draft or updates the active
  /// [StatusComposerState.editingDraftId] in place.
  Future<void> saveDraft() async {
    if (!_supportsDraft || !state.hasContent) return;
    if (state.isBusy) throw StateError('The composer is busy.');
    emit(state.copyWith(draftStatus: StatusDraftStatus.saving));
    try {
      final wasNew = state.editingDraftId == null;
      final saved = await _draftRepository!.save(
        _accountId!,
        StatusDraft(
          id: state.editingDraftId ?? '',
          content: state.content,
          photoPath: state.photo?.path,
          photoBytes: state.photo?.bytes,
        ),
      );
      if (!isClosed) {
        final updatedPhoto = state.photo == null
            ? null
            : StatusComposerPhoto(
                path: saved.photoPath ?? state.photo!.path,
                bytes: state.photo!.bytes,
              );
        emit(
          state.copyWith(
            editingDraftId: saved.id,
            savedContent: state.content,
            photo: updatedPhoto,
            clearPhoto: updatedPhoto == null,
            savedPhoto: updatedPhoto,
            clearSavedPhoto: updatedPhoto == null,
            draftCount: wasNew ? state.draftCount + 1 : state.draftCount,
            draftStatus: StatusDraftStatus.idle,
          ),
        );
      }
    } on Object catch (error, stackTrace) {
      if (!isClosed) {
        addError(error, stackTrace);
        emit(state.copyWith(draftStatus: StatusDraftStatus.idle));
      }
      rethrow;
    }
  }

  /// Deletes the currently opened draft when the user cleared all its content.
  Future<void> deleteEditingDraft() async {
    final editingId = state.editingDraftId;
    if (!_supportsDraft || editingId == null) return;
    if (state.isBusy) throw StateError('The composer is busy.');
    emit(state.copyWith(draftStatus: StatusDraftStatus.saving));
    try {
      await _draftRepository!.delete(_accountId!, editingId);
      if (!isClosed) {
        emit(
          state.copyWith(
            editingDraftId: null,
            savedContent: '',
            clearSavedPhoto: true,
            draftCount: state.draftCount > 0 ? state.draftCount - 1 : 0,
            draftStatus: StatusDraftStatus.idle,
          ),
        );
      }
    } on Object catch (error, stackTrace) {
      if (!isClosed) {
        addError(error, stackTrace);
        emit(state.copyWith(draftStatus: StatusDraftStatus.idle));
      }
      rethrow;
    }
  }

  /// Updates the draft text.
  void contentChanged(String content) {
    if (state.submissionStatus == StatusComposerSubmissionStatus.inProgress ||
        state.draftStatus == StatusDraftStatus.loading ||
        state.draftStatus == StatusDraftStatus.saving) {
      return;
    }
    emit(
      state.copyWith(
        content: content,
        submissionStatus: StatusComposerSubmissionStatus.initial,
        photoSelectionStatus:
            state.photoSelectionStatus == StatusPhotoSelectionStatus.failure ||
                state.photoSelectionStatus ==
                    StatusPhotoSelectionStatus.unsupportedFormat
            ? StatusPhotoSelectionStatus.idle
            : state.photoSelectionStatus,
        videoSelectionStatus:
            state.videoSelectionStatus == StatusVideoSelectionStatus.failure
            ? StatusVideoSelectionStatus.idle
            : state.videoSelectionStatus,
      ),
    );
  }

  /// Selects one photo while preserving the text and any previous selection.
  Future<void> pickPhoto() async {
    if (_inReplyToStatusId != null || _repostStatusId != null || state.isBusy) {
      return;
    }
    emit(
      state.copyWith(
        photoSelectionStatus: StatusPhotoSelectionStatus.picking,
        submissionStatus: StatusComposerSubmissionStatus.initial,
      ),
    );
    try {
      final photo = await _photoPicker.pickPhoto();
      if (isClosed) return;
      emit(
        state.copyWith(
          photo: photo,
          photoSelectionStatus: StatusPhotoSelectionStatus.idle,
          submissionStatus: StatusComposerSubmissionStatus.initial,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed) return;
      addError(error, stackTrace);
      emit(
        state.copyWith(
          photoSelectionStatus: error is StatusRepositoryPhotoFormatFailure
              ? StatusPhotoSelectionStatus.unsupportedFormat
              : StatusPhotoSelectionStatus.failure,
        ),
      );
    }
  }

  /// Selects a local video so the presentation layer can open the GIF trimmer.
  Future<void> pickVideo() async {
    final videoPicker = _videoPicker;
    if (videoPicker == null ||
        _inReplyToStatusId != null ||
        _repostStatusId != null ||
        state.isBusy) {
      return;
    }
    emit(
      state.copyWith(
        videoSelectionStatus: StatusVideoSelectionStatus.picking,
        pendingVideoPath: null,
        submissionStatus: StatusComposerSubmissionStatus.initial,
      ),
    );
    try {
      final path = await videoPicker.pickVideo();
      if (isClosed) return;
      if (path == null) {
        emit(
          state.copyWith(
            videoSelectionStatus: StatusVideoSelectionStatus.idle,
            pendingVideoPath: null,
          ),
        );
        return;
      }
      emit(
        state.copyWith(
          videoSelectionStatus: StatusVideoSelectionStatus.selected,
          pendingVideoPath: path,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed) return;
      addError(error, stackTrace);
      emit(
        state.copyWith(
          videoSelectionStatus: StatusVideoSelectionStatus.failure,
          pendingVideoPath: null,
        ),
      );
    }
  }

  /// Clears a consumed pending video path after opening the GIF trimmer.
  void consumePendingVideo() {
    if (state.videoSelectionStatus != StatusVideoSelectionStatus.selected &&
        state.pendingVideoPath == null) {
      return;
    }
    emit(
      state.copyWith(
        videoSelectionStatus: StatusVideoSelectionStatus.idle,
        pendingVideoPath: null,
      ),
    );
  }

  /// Attaches a generated GIF or local photo to the current draft.
  void attachPhoto(StatusComposerPhoto photo) {
    if (_inReplyToStatusId != null || _repostStatusId != null || state.isBusy) {
      return;
    }
    emit(
      state.copyWith(
        photo: photo,
        photoSelectionStatus: StatusPhotoSelectionStatus.idle,
        videoSelectionStatus: StatusVideoSelectionStatus.idle,
        pendingVideoPath: null,
        submissionStatus: StatusComposerSubmissionStatus.initial,
      ),
    );
  }

  /// Removes the attachment without discarding the draft text.
  void removePhoto() {
    if (state.isBusy) return;
    emit(
      state.copyWith(
        clearPhoto: true,
        photoSelectionStatus: StatusPhotoSelectionStatus.idle,
        videoSelectionStatus: StatusVideoSelectionStatus.idle,
        pendingVideoPath: null,
        submissionStatus: StatusComposerSubmissionStatus.initial,
      ),
    );
  }

  /// Publishes the current draft when it contains text or a photo.
  Future<void> publish() async {
    if (!state.canPublish) return;
    final content = state.content.trim();
    emit(
      state.copyWith(
        submissionStatus: StatusComposerSubmissionStatus.inProgress,
        photoSelectionStatus: StatusPhotoSelectionStatus.idle,
      ),
    );
    try {
      if (state.photo case final photo?) {
        await _statusRepository.createPhotoStatus(
          photoPath: photo.path,
          photoBytes: photo.bytes,
          text: content,
        );
      } else {
        await _statusRepository.createStatus(
          content,
          inReplyToStatusId: _inReplyToStatusId,
          repostStatusId: _repostStatusId,
        );
      }
      final editingId = state.editingDraftId;
      if (_supportsDraft && editingId != null) {
        try {
          await _draftRepository!.delete(_accountId!, editingId);
        } on Object catch (error, stackTrace) {
          // The server accepted the post; never invite a duplicate submission.
          addError(error, stackTrace);
        }
      }
      if (isClosed) return;
      emit(
        state.copyWith(
          submissionStatus: StatusComposerSubmissionStatus.success,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed) return;
      addError(error, stackTrace);
      emit(
        state.copyWith(
          submissionStatus: error is StatusRepositoryPhotoFormatFailure
              ? StatusComposerSubmissionStatus.unsupportedPhotoFormat
              : StatusComposerSubmissionStatus.failure,
          failureMessage: error is StatusRepositoryApiFailure
              ? error.message
              : null,
        ),
      );
    }
  }
}
