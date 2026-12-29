import 'package:equatable/equatable.dart';
import 'package:status_repository/status_repository.dart';

/// Lifecycle status of the drafts list.
enum DraftsStatus {
  /// No load has started yet.
  initial,

  /// Drafts are being read from local storage.
  loading,

  /// Drafts loaded successfully.
  success,

  /// Drafts could not be loaded.
  failure,
}

/// Immutable state for the drafts box.
final class DraftsState extends Equatable {
  /// Creates a drafts state.
  new({
    this.status = DraftsStatus.initial,
    List<StatusDraft> drafts = const [],
    Set<String> deletingIds = const {},
    this.deleteFailureCount = 0,
  }) : drafts = List.unmodifiable(drafts),
       deletingIds = Set.unmodifiable(deletingIds);

  /// Current list load lifecycle status.
  final DraftsStatus status;

  /// Saved drafts ordered newest first.
  final List<StatusDraft> drafts;

  /// Draft identifiers currently being deleted.
  final Set<String> deletingIds;

  /// Monotonically increasing counter emitted when a delete fails.
  final int deleteFailureCount;

  /// Returns a copy with updated fields.
  DraftsState copyWith({
    DraftsStatus? status,
    List<StatusDraft>? drafts,
    Set<String>? deletingIds,
    int? deleteFailureCount,
  }) {
    return DraftsState(
      status: status ?? this.status,
      drafts: drafts ?? this.drafts,
      deletingIds: deletingIds ?? this.deletingIds,
      deleteFailureCount: deleteFailureCount ?? this.deleteFailureCount,
    );
  }

  @override
  List<Object?> get props => [status, drafts, deletingIds, deleteFailureCount];
}
