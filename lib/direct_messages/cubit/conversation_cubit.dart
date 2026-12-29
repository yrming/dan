import 'package:bloc/bloc.dart';
import 'package:dan/direct_messages/cubit/conversation_state.dart';
import 'package:direct_message_repository/direct_message_repository.dart';

/// Loads the messages exchanged with one peer account.
class ConversationCubit extends Cubit<ConversationState> {
  /// Creates a conversation cubit.
  new({
    required this._directMessageRepository,
    required this._userId,
    required this._activeAccountId,
    String? initialPeerScreenName,
  }) : _initialPeerScreenName = initialPeerScreenName,
       super(ConversationInitial(peerScreenName: initialPeerScreenName));

  final DirectMessageRepository _directMessageRepository;
  final String _userId;
  final String? _activeAccountId;
  final String? _initialPeerScreenName;
  final Set<String> _deletedMessageIds = <String>{};
  int _deletedSinceLastFetch = 0;
  bool _isLoading = false;

  static const _pageSize = 20;

  /// Loads the messages exchanged with the peer account.
  Future<void> load() async {
    if (_isLoading) return;
    _isLoading = true;
    _deletedMessageIds.clear();
    _deletedSinceLastFetch = 0;
    emit(ConversationLoadInProgress(peerScreenName: _initialPeerScreenName));
    try {
      final page = await _directMessageRepository.getConversation(
        _userId,
        limit: _pageSize,
        page: 1,
      );
      if (isClosed) return;
      emit(
        ConversationLoadSuccess(
          messages: List<DirectMessage>.unmodifiable(page.messages),
          hasMore: page.hasMore,
          nextPage: page.nextPage,
          peerScreenName:
              _initialPeerScreenName ?? _peerScreenNameFrom(page.messages),
        ),
      );
    } on Object catch (error) {
      if (isClosed) return;
      emit(
        ConversationLoadFailure(
          peerScreenName: _initialPeerScreenName,
          message: error is DirectMessageRepositoryApiFailure
              ? error.message
              : null,
        ),
      );
    } finally {
      _isLoading = false;
    }
  }

  /// Loads one earlier page of messages and prepends it to the list.
  Future<void> loadMore() async {
    final currentState = state;
    if (currentState is! ConversationLoadSuccess ||
        !currentState.hasMore ||
        currentState.nextPage == null ||
        currentState.historyLoadStatus ==
            ConversationHistoryLoadStatus.inProgress) {
      return;
    }

    final requestPage = currentState.nextPage!;
    final effectivePage = _deletedSinceLastFetch > 0 && requestPage > 1
        ? (requestPage - (_deletedSinceLastFetch + _pageSize - 1) ~/ _pageSize)
              .clamp(1, requestPage)
        : requestPage;
    final deletedCountAtStart = _deletedSinceLastFetch;
    emit(
      currentState.copyWith(
        historyLoadStatus: ConversationHistoryLoadStatus.inProgress,
        deletionStatus:
            currentState.deletionStatus == ConversationDeletionStatus.failure
            ? ConversationDeletionStatus.idle
            : currentState.deletionStatus,
      ),
    );
    try {
      final page = await _directMessageRepository.getConversation(
        _userId,
        limit: _pageSize,
        page: effectivePage,
      );
      if (isClosed) return;
      _deletedSinceLastFetch = (_deletedSinceLastFetch - deletedCountAtStart)
          .clamp(0, _deletedSinceLastFetch);
      final latestState = state;
      if (latestState is! ConversationLoadSuccess) return;
      final knownMessageIds = latestState.messages
          .map((message) => message.id)
          .toSet();
      final olderMessages = page.messages
          .where(
            (message) =>
                !knownMessageIds.contains(message.id) &&
                !_deletedMessageIds.contains(message.id),
          )
          .toList();
      final nextPage = page.nextPage;
      final hasMore =
          page.hasMore && nextPage != null && nextPage != effectivePage;
      emit(
        latestState.copyWith(
          // The array is newest first, so the older page goes to the end
          // (the visual top of the chronologically rendered transcript).
          messages: List<DirectMessage>.unmodifiable([
            ...latestState.messages,
            ...olderMessages,
          ]),
          hasMore: hasMore,
          nextPage: hasMore ? nextPage : null,
          historyLoadStatus: ConversationHistoryLoadStatus.idle,
        ),
      );
    } on Object catch (error) {
      if (isClosed) return;
      final latestState = state;
      if (latestState is! ConversationLoadSuccess) return;
      emit(
        latestState.copyWith(
          historyLoadStatus: ConversationHistoryLoadStatus.failure,
          failureMessage: error is DirectMessageRepositoryApiFailure
              ? error.message
              : null,
        ),
      );
    }
  }

  /// Sends [text] to the conversation peer and adds the result to the list.
  Future<void> sendMessage(String text) async {
    final currentState = state;
    if (currentState is! ConversationLoadSuccess ||
        currentState.sendStatus == ConversationSendStatus.inProgress ||
        text.trim().isEmpty) {
      return;
    }

    emit(
      currentState.copyWith(
        sendStatus: ConversationSendStatus.inProgress,
        deletionStatus:
            currentState.deletionStatus == ConversationDeletionStatus.failure
            ? ConversationDeletionStatus.idle
            : currentState.deletionStatus,
      ),
    );
    try {
      final message = await _directMessageRepository.sendMessage(
        _userId,
        text.trim(),
      );
      if (isClosed) return;
      final latestState = state;
      if (latestState is! ConversationLoadSuccess) return;
      emit(
        latestState.copyWith(
          messages: List<DirectMessage>.unmodifiable([
            message,
            ...latestState.messages,
          ]),
          sendStatus: ConversationSendStatus.idle,
        ),
      );
    } on Object catch (error) {
      if (isClosed) return;
      final latestState = state;
      if (latestState is! ConversationLoadSuccess) return;
      emit(
        latestState.copyWith(
          sendStatus: ConversationSendStatus.failure,
          failureMessage: error is DirectMessageRepositoryApiFailure
              ? error.message
              : null,
        ),
      );
    }
  }

  /// Deletes [messageId] and removes it from the transcript.
  Future<void> deleteMessage(String messageId) async {
    final currentState = state;
    if (currentState is! ConversationLoadSuccess ||
        currentState.deletionStatus == ConversationDeletionStatus.inProgress) {
      return;
    }

    emit(
      currentState.copyWith(
        deletionStatus: ConversationDeletionStatus.inProgress,
      ),
    );
    try {
      await _directMessageRepository.deleteMessage(messageId);
      if (isClosed) return;
      _deletedMessageIds.add(messageId);
      _deletedSinceLastFetch += 1;
      final latestState = state;
      if (latestState is! ConversationLoadSuccess) return;
      emit(
        latestState.copyWith(
          messages: List<DirectMessage>.unmodifiable(
            latestState.messages.where((message) => message.id != messageId),
          ),
          deletionStatus: ConversationDeletionStatus.idle,
        ),
      );
    } on Object catch (error) {
      if (isClosed) return;
      final latestState = state;
      if (latestState is! ConversationLoadSuccess) return;
      emit(
        latestState.copyWith(
          deletionStatus: ConversationDeletionStatus.failure,
          failureMessage: error is DirectMessageRepositoryApiFailure
              ? error.message
              : null,
        ),
      );
    }
  }

  String? _peerScreenNameFrom(List<DirectMessage> messages) {
    for (final message in messages) {
      if (message.senderId != _activeAccountId) {
        return message.senderScreenName;
      }
    }
    return null;
  }
}
