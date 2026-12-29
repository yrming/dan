import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:direct_message_repository/direct_message_repository.dart';
import 'package:equatable/equatable.dart';

part 'conversation_list_event.dart';
part 'conversation_list_state.dart';

/// Coordinates loading, refresh, and pagination for one conversation list.
class ConversationListBloc
    extends Bloc<ConversationListEvent, ConversationListState> {
  /// Creates a conversation list bloc.
  new({required this._directMessageRepository, this._accountId})
    : super(const ConversationListState()) {
    on<ConversationListConversationOpened>(_onConversationOpened);
    on<ConversationListInitialLoadRequested>(
      _onInitialLoadRequested,
      transformer: restartable(),
    );
    on<ConversationListRefreshRequested>(
      _onRefreshRequested,
      transformer: restartable(),
    );
    on<ConversationListLoadMoreRequested>(
      _onLoadMoreRequested,
      transformer: droppable(),
    );
    on<ConversationListMessageChanged>(
      _onMessageChanged,
      transformer: sequential(),
    );

    _messageChangesSubscription = _directMessageRepository.messageChanges
        .listen(
          (change) => add(ConversationListMessageChanged(change: change)),
          onError: addError,
        );
  }

  final DirectMessageRepository _directMessageRepository;
  final String? _accountId;
  final Set<String> _openedDuringRequest = <String>{};
  int _requestVersion = 0;

  late final StreamSubscription<DirectMessageChange>
  _messageChangesSubscription;

  static const _pageSize = 20;

  @override
  Future<void> close() async {
    await _messageChangesSubscription.cancel();
    return await super.close();
  }

  void _onConversationOpened(
    ConversationListConversationOpened event,
    Emitter<ConversationListState> emit,
  ) {
    _openedDuringRequest.add(event.userId);
    emit(
      state.copyWith(
        conversations: List.unmodifiable([
          for (final conversation in state.conversations)
            if (conversation.otherUserId == event.userId &&
                conversation.hasUnread)
              conversation.copyWith(hasUnread: false)
            else
              conversation,
        ]),
      ),
    );
  }

  Future<void> _onInitialLoadRequested(
    ConversationListInitialLoadRequested event,
    Emitter<ConversationListState> emit,
  ) async {
    final requestVersion = ++_requestVersion;
    _openedDuringRequest.clear();
    emit(const ConversationListState(status: ConversationListStatus.loading));
    try {
      final page = await _fetchPage(page: 1);
      if (emit.isDone || requestVersion != _requestVersion) return;
      emit(_stateFromFirstPage(page));
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      if (emit.isDone || requestVersion != _requestVersion) return;
      emit(
        ConversationListState(
          status: ConversationListStatus.failure,
          failureMessage: error is DirectMessageRepositoryApiFailure
              ? error.message
              : null,
        ),
      );
    }
  }

  Future<void> _onRefreshRequested(
    ConversationListRefreshRequested event,
    Emitter<ConversationListState> emit,
  ) async {
    final requestVersion = ++_requestVersion;
    _openedDuringRequest.clear();
    emit(
      state.copyWith(
        refreshStatus: ConversationRefreshStatus.inProgress,
        loadMoreStatus: ConversationLoadMoreStatus.idle,
      ),
    );
    try {
      final page = await _fetchPage(page: 1);
      if (emit.isDone || requestVersion != _requestVersion) return;
      final conversations = _applyOpenedUnreadState(page.conversations);
      emit(
        state.copyWith(
          status: conversations.isEmpty
              ? ConversationListStatus.empty
              : ConversationListStatus.success,
          refreshStatus: ConversationRefreshStatus.idle,
          conversations: conversations,
          hasMore: page.hasMore,
          nextPage: page.nextPage,
        ),
      );
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      if (emit.isDone || requestVersion != _requestVersion) return;
      emit(
        state.copyWith(
          refreshStatus: ConversationRefreshStatus.failure,
          failureMessage: error is DirectMessageRepositoryApiFailure
              ? error.message
              : null,
        ),
      );
    }
  }

  Future<void> _onLoadMoreRequested(
    ConversationListLoadMoreRequested event,
    Emitter<ConversationListState> emit,
  ) async {
    if (state.status != ConversationListStatus.success ||
        state.refreshStatus == ConversationRefreshStatus.inProgress ||
        state.loadMoreStatus == ConversationLoadMoreStatus.inProgress ||
        !state.hasMore ||
        state.nextPage == null) {
      return;
    }

    final requestVersion = _requestVersion;
    final requestPage = state.nextPage!;
    emit(state.copyWith(loadMoreStatus: ConversationLoadMoreStatus.inProgress));
    try {
      final page = await _fetchPage(page: requestPage);
      if (emit.isDone || requestVersion != _requestVersion) return;
      final conversations = _mergeConversations(
        state.conversations,
        page.conversations,
      );
      final nextPage = page.nextPage;
      final hasMore =
          page.hasMore && nextPage != null && nextPage != requestPage;
      emit(
        state.copyWith(
          loadMoreStatus: ConversationLoadMoreStatus.idle,
          conversations: conversations,
          hasMore: hasMore,
          nextPage: hasMore ? nextPage : null,
        ),
      );
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      if (emit.isDone || requestVersion != _requestVersion) return;
      emit(
        state.copyWith(
          loadMoreStatus: ConversationLoadMoreStatus.failure,
          failureMessage: error is DirectMessageRepositoryApiFailure
              ? error.message
              : null,
        ),
      );
    }
  }

  /// Applies repository mutations (sent or deleted messages) by reloading the
  /// authoritative first page of conversation summaries.
  Future<void> _onMessageChanged(
    ConversationListMessageChanged event,
    Emitter<ConversationListState> emit,
  ) async {
    if (_accountId != null && event.change.accountId != _accountId) return;
    if (event.change is! DirectMessageDeleted &&
        event.change is! DirectMessageSent) {
      return;
    }
    if (state.status != ConversationListStatus.success &&
        state.status != ConversationListStatus.empty) {
      return;
    }
    final requestVersion = ++_requestVersion;
    _openedDuringRequest.clear();
    try {
      final page = await _fetchPage(page: 1);
      if (emit.isDone || requestVersion != _requestVersion) return;
      final firstPage = _applyOpenedUnreadState(page.conversations);
      final hasPaginatedTail = state.conversations.length > _pageSize;
      final conversations = hasPaginatedTail
          ? _mergeConversations(firstPage, state.conversations.skip(_pageSize))
          : firstPage;
      emit(
        state.copyWith(
          status: conversations.isEmpty
              ? ConversationListStatus.empty
              : ConversationListStatus.success,
          refreshStatus: ConversationRefreshStatus.idle,
          loadMoreStatus: ConversationLoadMoreStatus.idle,
          conversations: conversations,
          hasMore: hasPaginatedTail ? state.hasMore : page.hasMore,
          nextPage: hasPaginatedTail ? state.nextPage : page.nextPage,
        ),
      );
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      if (emit.isDone || requestVersion != _requestVersion) return;
      final resetRefresh =
          state.refreshStatus == ConversationRefreshStatus.inProgress;
      final resetLoadMore =
          state.loadMoreStatus == ConversationLoadMoreStatus.inProgress;
      if (resetRefresh || resetLoadMore) {
        emit(
          state.copyWith(
            refreshStatus: resetRefresh
                ? ConversationRefreshStatus.idle
                : state.refreshStatus,
            loadMoreStatus: resetLoadMore
                ? ConversationLoadMoreStatus.idle
                : state.loadMoreStatus,
          ),
        );
      }
    }
  }

  Future<DirectMessageConversationPage> _fetchPage({required int page}) {
    return _directMessageRepository.getConversationList(
      limit: _pageSize,
      page: page,
    );
  }

  ConversationListState _stateFromFirstPage(
    DirectMessageConversationPage page,
  ) {
    final conversations = _applyOpenedUnreadState(page.conversations);
    return ConversationListState(
      status: conversations.isEmpty
          ? ConversationListStatus.empty
          : ConversationListStatus.success,
      conversations: conversations,
      hasMore: page.hasMore,
      nextPage: page.nextPage,
    );
  }

  List<DirectMessageConversation> _applyOpenedUnreadState(
    Iterable<DirectMessageConversation> conversations,
  ) {
    return List<DirectMessageConversation>.unmodifiable([
      for (final conversation in conversations)
        if (_openedDuringRequest.contains(conversation.otherUserId) &&
            conversation.hasUnread)
          conversation.copyWith(hasUnread: false)
        else
          conversation,
    ]);
  }

  List<DirectMessageConversation> _mergeConversations(
    Iterable<DirectMessageConversation> first,
    Iterable<DirectMessageConversation> second,
  ) {
    final conversationsByUserId = <String, DirectMessageConversation>{};
    for (final conversation in first) {
      conversationsByUserId[conversation.otherUserId] = conversation;
    }
    for (final conversation in second) {
      conversationsByUserId.putIfAbsent(
        conversation.otherUserId,
        () => conversation,
      );
    }
    return List<DirectMessageConversation>.unmodifiable(
      conversationsByUserId.values,
    );
  }
}
