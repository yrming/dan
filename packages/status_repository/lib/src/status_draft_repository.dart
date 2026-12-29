import 'dart:io';
import 'dart:typed_data';

import 'package:equatable/equatable.dart';
import 'package:status_draft_storage/status_draft_storage.dart';
import 'package:status_repository/src/exceptions/exceptions.dart';

/// A saved original status draft, including an optional photo attachment.
final class StatusDraft extends Equatable {
  /// Creates an immutable draft.
  ///
  /// Leave [id] empty for an unsaved draft; [StatusDraftRepository.save]
  /// assigns a durable identifier and timestamp.
  new({
    required this.content,
    this.id = '',
    DateTime? updatedAt,
    this.photoPath,
    Uint8List? photoBytes,
  }) : updatedAt = updatedAt?.toUtc(),
       photoBytes = photoBytes == null
           ? null
           : Uint8List.fromList(photoBytes).asUnmodifiableView();

  /// Unique draft identifier within an account, empty before first save.
  final String id;

  /// Exact text entered by the author.
  final String content;

  /// Timestamp when this draft was last saved (UTC), when persisted.
  final DateTime? updatedAt;

  /// Durable local path of the attached photo, if any.
  final String? photoPath;

  /// Saved photo bytes, populated when loading a single draft for editing.
  final Uint8List? photoBytes;

  @override
  List<Object?> get props => [id, content, updatedAt, photoPath, photoBytes];
}

/// Domain interface for per-account local status drafts.
class StatusDraftRepository {
  /// Creates a repository with injected local storage and optional clock.
  const new({
    required StatusDraftStorage storage,
    DateTime Function() now = DateTime.now,
  }) : this._(storage, now);

  const new _(this._storage, this._now);

  /// Wires file storage with a platform directory provider.
  factory local({
    required Future<Directory> Function() directory,
    DateTime Function() now = DateTime.now,
  }) => StatusDraftRepository(
    storage: StatusDraftStorage(directory: directory),
    now: now,
  );

  final StatusDraftStorage _storage;
  final DateTime Function() _now;

  void _validateAccountId(String accountId) {
    if (accountId.trim().isEmpty) {
      throw ArgumentError.value(accountId, 'accountId', 'Must not be empty.');
    }
  }

  void _validateDraftId(String draftId) {
    if (draftId.trim().isEmpty) {
      throw ArgumentError.value(draftId, 'draftId', 'Must not be empty.');
    }
  }

  /// Lists all drafts belonging to [accountId], newest first, without loading
  /// attachment bytes into memory.
  Future<List<StatusDraft>> list(String accountId) async {
    _validateAccountId(accountId);
    try {
      final stored = await _storage.list(accountId);
      return List.unmodifiable(
        stored.map(
          (draft) => StatusDraft(
            id: draft.id,
            content: draft.content,
            updatedAt: draft.updatedAt,
            photoPath: draft.photoPath,
          ),
        ),
      );
    } on Object catch (error, stackTrace) {
      Error.throwWithStackTrace(
        StatusRepositoryDraftFailure(cause: error),
        stackTrace,
      );
    }
  }

  /// Loads one draft belonging to [accountId], including attachment bytes.
  Future<StatusDraft?> load(String accountId, String draftId) async {
    _validateAccountId(accountId);
    _validateDraftId(draftId);
    try {
      final draft = await _storage.read(accountId, draftId);
      if (draft == null) return null;
      return StatusDraft(
        id: draft.id,
        content: draft.content,
        updatedAt: draft.updatedAt,
        photoPath: draft.photoPath,
        photoBytes: draft.photoBytes,
      );
    } on Object catch (error, stackTrace) {
      Error.throwWithStackTrace(
        StatusRepositoryDraftFailure(cause: error),
        stackTrace,
      );
    }
  }

  /// Creates or updates a draft and returns the persisted result.
  Future<StatusDraft> save(String accountId, StatusDraft draft) async {
    _validateAccountId(accountId);
    try {
      final saved = await _storage.write(
        accountId,
        StoredStatusDraft(
          id: draft.id,
          content: draft.content,
          updatedAt: (draft.updatedAt ?? _now()).toUtc(),
          photoPath: draft.photoPath,
          photoBytes: draft.photoBytes,
        ),
      );
      return StatusDraft(
        id: saved.id,
        content: saved.content,
        updatedAt: saved.updatedAt,
        photoPath: saved.photoPath,
        photoBytes: saved.photoBytes,
      );
    } on Object catch (error, stackTrace) {
      Error.throwWithStackTrace(
        StatusRepositoryDraftFailure(cause: error),
        stackTrace,
      );
    }
  }

  /// Deletes a single draft belonging to [accountId].
  Future<void> delete(String accountId, String draftId) async {
    _validateAccountId(accountId);
    _validateDraftId(draftId);
    try {
      await _storage.delete(accountId, draftId);
    } on Object catch (error, stackTrace) {
      Error.throwWithStackTrace(
        StatusRepositoryDraftFailure(cause: error),
        stackTrace,
      );
    }
  }

  /// Deletes every draft belonging to [accountId].
  Future<void> clearAll(String accountId) async {
    _validateAccountId(accountId);
    try {
      await _storage.deleteAll(accountId);
    } on Object catch (error, stackTrace) {
      Error.throwWithStackTrace(
        StatusRepositoryDraftFailure(cause: error),
        stackTrace,
      );
    }
  }
}
