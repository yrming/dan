part of 'status_composer_cubit.dart';

/// Lifecycle of the system photo picker.
enum StatusPhotoSelectionStatus { idle, picking, failure, unsupportedFormat }

/// Lifecycle of selecting a video to trim into an animated GIF.
enum StatusVideoSelectionStatus { idle, picking, selected, failure }

/// Lifecycle of local draft operations.
enum StatusDraftStatus { idle, loading, restored, saving, failure }

/// Status composer submission status.
enum StatusComposerSubmissionStatus {
  /// No submission has been requested.
  initial,

  /// A submission is in progress.
  inProgress,

  /// The status was published successfully.
  success,

  /// The status could not be published.
  failure,

  /// The attachment is not a supported photo format.
  unsupportedPhotoFormat,
}

/// Immutable state for the status composer.
final class StatusComposerState extends Equatable {
  /// Creates a status composer state.
  const new({
    this.content = '',
    this.savedContent = '',
    this.editingDraftId,
    this.draftCount = 0,
    this.draftStatus = StatusDraftStatus.idle,
    this.submissionStatus = StatusComposerSubmissionStatus.initial,
    this.photo,
    this.savedPhoto,
    this.photoSelectionStatus = StatusPhotoSelectionStatus.idle,
    this.videoSelectionStatus = StatusVideoSelectionStatus.idle,
    this.pendingVideoPath,
    this.failureMessage,
  });

  /// Current draft text.
  final String content;

  /// Persisted baseline text for [editingDraftId] (empty for new composes).
  final String savedContent;

  /// Identifier of the draft currently open for editing, or `null` when
  /// composing a brand-new status.
  final String? editingDraftId;

  /// Total saved drafts available for the active account.
  final int draftCount;

  /// Current local draft operation.
  final StatusDraftStatus draftStatus;

  /// Whether there is text or an attachment to preserve.
  bool get hasContent => content.trim().isNotEmpty || photo != null;

  /// Whether the editor differs from its persisted baseline.
  bool get hasUnsavedChanges => editingDraftId == null
      ? hasContent
      : content != savedContent || photo != savedPhoto;

  /// Maximum number of user-perceived characters in a status.
  static const maximumCharacterCount = 140;

  /// Remaining characters, negative when the draft exceeds the limit.
  int get remainingCharacters =>
      maximumCharacterCount - content.characters.length;

  /// Current submission lifecycle status.
  final StatusComposerSubmissionStatus submissionStatus;

  /// Optional attachment for a new status.
  final StatusComposerPhoto? photo;

  /// Persisted baseline attachment for [editingDraftId].
  final StatusComposerPhoto? savedPhoto;

  /// Whether photo selection is running or has failed.
  final StatusPhotoSelectionStatus photoSelectionStatus;

  /// Whether video selection for GIF creation is running or has completed.
  final StatusVideoSelectionStatus videoSelectionStatus;

  /// Local video path awaiting navigation into the GIF trimmer.
  final String? pendingVideoPath;

  /// Localized or server-supplied failure message for the last publish attempt.
  final String? failureMessage;

  /// Blocks competing selection, removal, or submission operations.
  bool get isBusy =>
      draftStatus == StatusDraftStatus.loading ||
      draftStatus == StatusDraftStatus.saving ||
      photoSelectionStatus == StatusPhotoSelectionStatus.picking ||
      videoSelectionStatus == StatusVideoSelectionStatus.picking ||
      submissionStatus == StatusComposerSubmissionStatus.inProgress;

  /// Whether the draft can be submitted now.
  bool get canPublish =>
      (content.trim().isNotEmpty || photo != null) &&
      remainingCharacters >= 0 &&
      !isBusy;

  /// Returns a copy with updated fields.
  StatusComposerState copyWith({
    String? content,
    String? savedContent,
    Object? editingDraftId = _unset,
    int? draftCount,
    StatusDraftStatus? draftStatus,
    StatusComposerSubmissionStatus? submissionStatus,
    StatusComposerPhoto? photo,
    bool clearPhoto = false,
    StatusComposerPhoto? savedPhoto,
    bool clearSavedPhoto = false,
    StatusPhotoSelectionStatus? photoSelectionStatus,
    StatusVideoSelectionStatus? videoSelectionStatus,
    Object? pendingVideoPath = _unset,
    Object? failureMessage = _unset,
  }) {
    return StatusComposerState(
      content: content ?? this.content,
      savedContent: savedContent ?? this.savedContent,
      editingDraftId: editingDraftId == _unset
          ? this.editingDraftId
          : editingDraftId as String?,
      draftCount: draftCount ?? this.draftCount,
      draftStatus: draftStatus ?? this.draftStatus,
      submissionStatus: submissionStatus ?? this.submissionStatus,
      photo: clearPhoto ? null : photo ?? this.photo,
      savedPhoto: clearSavedPhoto ? null : savedPhoto ?? this.savedPhoto,
      photoSelectionStatus: photoSelectionStatus ?? this.photoSelectionStatus,
      videoSelectionStatus: videoSelectionStatus ?? this.videoSelectionStatus,
      pendingVideoPath: pendingVideoPath == _unset
          ? this.pendingVideoPath
          : pendingVideoPath as String?,
      failureMessage: failureMessage == _unset
          ? this.failureMessage
          : failureMessage as String?,
    );
  }

  @override
  List<Object?> get props => [
    content,
    savedContent,
    editingDraftId,
    draftCount,
    draftStatus,
    submissionStatus,
    photo,
    savedPhoto,
    photoSelectionStatus,
    videoSelectionStatus,
    pendingVideoPath,
    failureMessage,
  ];
}

const _unset = Object();
