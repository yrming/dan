import 'package:bloc/bloc.dart';
import 'package:dan/drafts/cubit/drafts_state.dart';
import 'package:status_repository/status_repository.dart';

/// Coordinates loading and deleting saved drafts for the active account.
class DraftsCubit extends Cubit<DraftsState> {
  /// Creates a drafts cubit.
  new({
    required StatusDraftRepository draftRepository,
    required String? accountId,
  }) : this._(draftRepository, accountId);

  new _(this._draftRepository, this._accountId) : super(DraftsState());

  final StatusDraftRepository _draftRepository;
  final String? _accountId;

  /// Loads all saved drafts for the active account.
  Future<void> load() async {
    final accountId = _accountId;
    if (accountId == null) {
      emit(DraftsState(status: DraftsStatus.success));
      return;
    }
    emit(state.copyWith(status: DraftsStatus.loading));
    try {
      final drafts = await _draftRepository.list(accountId);
      if (isClosed) return;
      emit(state.copyWith(status: DraftsStatus.success, drafts: drafts));
    } on Object catch (error, stackTrace) {
      if (isClosed) return;
      addError(error, stackTrace);
      emit(state.copyWith(status: DraftsStatus.failure));
    }
  }

  /// Deletes a single draft by [draftId].
  Future<void> deleteDraft(String draftId) async {
    final accountId = _accountId;
    if (accountId == null || state.deletingIds.contains(draftId)) return;

    emit(state.copyWith(deletingIds: {...state.deletingIds, draftId}));
    try {
      await _draftRepository.delete(accountId, draftId);
      if (isClosed) return;
      emit(
        state.copyWith(
          drafts: state.drafts.where((draft) => draft.id != draftId).toList(),
          deletingIds: state.deletingIds.where((id) => id != draftId).toSet(),
        ),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed) return;
      addError(error, stackTrace);
      emit(
        state.copyWith(
          deletingIds: state.deletingIds.where((id) => id != draftId).toSet(),
          deleteFailureCount: state.deleteFailureCount + 1,
        ),
      );
    }
  }
}
