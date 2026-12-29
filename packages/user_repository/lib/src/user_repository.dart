import 'dart:collection';

import 'package:user_api_client/user_api_client.dart';
import 'package:user_repository/src/exceptions/block_action_failure.dart';
import 'package:user_repository/src/exceptions/follow_action_failure.dart';
import 'package:user_repository/src/exceptions/user_repository_api_failure.dart';
import 'package:user_repository/src/exceptions/user_repository_unknown_failure.dart';
import 'package:user_repository/src/models/models.dart';

/// Repository for loading and temporarily caching Fanfou user profiles.
class UserRepository {
  /// Creates a user repository.
  factory({required UserApiClient userApiClient}) {
    return UserRepository._(userApiClient);
  }

  /// Creates a user repository backed by a [UserApiClient] using
  /// [clientFactory].
  factory fanfou({required UserClientFactory clientFactory}) {
    return UserRepository._(UserApiClient(clientFactory: clientFactory));
  }

  new _(this._userApiClient);

  /// Number of users in a full following or followers page.
  static const int relationPageSize = UserApiClient.relationPageSize;

  static const int _maxCacheEntries = 200;

  final UserApiClient _userApiClient;
  final LinkedHashMap<String, UserProfile> _cache =
      LinkedHashMap<String, UserProfile>();
  final Map<String, int> _userInvalidationEpochs = <String, int>{};
  int _cacheEpoch = 0;

  /// Clears all cached user profiles (e.g. when switching or signing out of an
  /// account so viewer-relative fields are never leaked across accounts).
  void clearCache() {
    _cacheEpoch += 1;
    _cache.clear();
    _userInvalidationEpochs.clear();
  }

  /// Evicts one cached user profile and invalidates any in-flight fetch for
  /// [userId] without discarding unrelated cached profiles.
  void invalidateUser(String userId) {
    _cache.remove(userId);
    _userInvalidationEpochs[userId] =
        (_userInvalidationEpochs[userId] ?? 0) + 1;
  }

  /// Loads unread notification counters for the active account.
  Future<UserNotificationCounts> getNotificationCounts() async {
    try {
      final response = await _userApiClient.getNotificationCounts();
      return UserNotificationCounts(
        mentions: response.mentions,
        directMessages: response.directMessages,
        friendRequests: response.friendRequests,
      );
    } on UserApiClientApiFailure catch (error) {
      throw UserRepositoryApiFailure(
        statusCode: error.statusCode,
        message: error.message,
      );
    } on UserApiClientUnknownFailure catch (error) {
      throw UserRepositoryUnknownFailure(cause: error);
    }
  }

  /// Returns the latest cached profile for [userId], when available.
  UserProfile? getCachedUser(String userId) {
    final existing = _cache.remove(userId);
    if (existing != null) {
      _cache[userId] = existing;
    }
    return existing;
  }

  /// Stores a profile summary so navigation can render it immediately.
  ///
  /// Existing non-null profile fields are retained when a later summary does
  /// not include them.
  void cacheUser(UserProfile user) {
    final cached = _cache.remove(user.id);
    _putCache(cached == null ? user : user.mergeWith(cached));
  }

  void _putCache(UserProfile user) {
    _cache[user.id] = user;
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// Loads a complete user profile and refreshes the cache.
  Future<UserProfile> getUser(String userId) async {
    final epoch = _cacheEpoch;
    final userEpoch = _userInvalidationEpochs[userId] ?? 0;
    try {
      final response = await _userApiClient.getUser(userId);
      final user = _mapUser(response);
      if (epoch == _cacheEpoch &&
          userEpoch == (_userInvalidationEpochs[user.id] ?? 0)) {
        _cache.remove(user.id);
        _putCache(user);
      }
      return user;
    } on UserApiClientApiFailure catch (error) {
      throw UserRepositoryApiFailure(
        statusCode: error.statusCode,
        message: error.message,
      );
    } on UserApiClientUnknownFailure catch (error) {
      throw UserRepositoryUnknownFailure(cause: error);
    }
  }

  /// Whether [userId] follows [targetUserId].
  Future<bool> isFollowing({
    required String userId,
    required String targetUserId,
  }) async {
    try {
      return await _userApiClient.isFollowing(
        userId: userId,
        targetUserId: targetUserId,
      );
    } on UserApiClientApiFailure catch (error) {
      throw UserRepositoryApiFailure(
        statusCode: error.statusCode,
        message: error.message,
      );
    } on UserApiClientUnknownFailure catch (error) {
      throw UserRepositoryUnknownFailure(cause: error);
    }
  }

  /// Whether the active account has blocked [userId].
  Future<bool> isBlocked(String userId) async {
    try {
      return await _userApiClient.isBlocked(userId);
    } on UserApiClientApiFailure catch (error) {
      throw BlockActionFailure(message: error.message);
    } on UserApiClientUnknownFailure catch (error) {
      throw UserRepositoryUnknownFailure(cause: error);
    }
  }

  /// Blocks or unblocks [userId] and returns the confirmed state.
  Future<bool> setBlocked(String userId, {required bool blocked}) async {
    try {
      final result = await _userApiClient.setBlocked(userId, blocked: blocked);
      invalidateUser(userId);
      return result;
    } on UserApiClientApiFailure catch (error) {
      throw BlockActionFailure(message: error.message);
    } on UserApiClientUnknownFailure catch (error) {
      throw UserRepositoryUnknownFailure(cause: error);
    }
  }

  /// Changes following status and invalidates potentially stale profile counts.
  Future<bool> setFollowing(String userId, {required bool following}) async {
    try {
      final result = await _userApiClient.setFollowing(
        userId,
        following: following,
      );
      invalidateUser(userId);
      return result;
    } on UserApiClientApiFailure catch (error) {
      final message = error.message?.trim();
      throw FollowActionFailure(
        message: message == null || message.isEmpty ? null : message,
      );
    } on UserApiClientUnknownFailure catch (error) {
      throw UserRepositoryUnknownFailure(cause: error);
    }
  }

  /// Returns blocked users for the active account and caches their profiles.
  Future<List<UserProfile>> getBlockedUsers({int page = 1}) async =>
      await _loadUsers(() => _userApiClient.getBlockedUsers(page: page));

  /// Removes [userId] from the active account's blacklist.
  Future<UserProfile> removeBlockedUser(String userId) async {
    try {
      final profile = _mapUser(await _userApiClient.removeBlockedUser(userId));
      invalidateUser(userId);
      return profile;
    } on UserApiClientApiFailure catch (error) {
      throw BlockActionFailure(message: error.message);
    } on UserApiClientUnknownFailure catch (error) {
      throw UserRepositoryUnknownFailure(cause: error);
    }
  }

  /// Returns incoming follow requests for the active account.
  Future<List<UserProfile>> getFollowRequests({int page = 1}) async =>
      await _loadUsers(() => _userApiClient.getFollowRequests(page: page));

  /// Accepts an incoming follow request.
  Future<UserProfile> acceptFollowRequest(String userId) async {
    final epoch = _cacheEpoch;
    final userEpoch = _userInvalidationEpochs[userId] ?? 0;
    try {
      final user = await _userApiClient.acceptFollowRequest(userId);
      final profile = _mapUser(user);
      if (epoch == _cacheEpoch &&
          userEpoch == (_userInvalidationEpochs[profile.id] ?? 0)) {
        cacheUser(profile);
      }
      return profile;
    } on UserApiClientApiFailure catch (error) {
      throw FollowActionFailure(message: error.message);
    } on UserApiClientUnknownFailure catch (error) {
      throw UserRepositoryUnknownFailure(cause: error);
    }
  }

  /// Ignores an incoming follow request.
  Future<UserProfile> ignoreFollowRequest(String userId) async {
    final epoch = _cacheEpoch;
    final userEpoch = _userInvalidationEpochs[userId] ?? 0;
    try {
      final user = await _userApiClient.ignoreFollowRequest(userId);
      final profile = _mapUser(user);
      if (epoch == _cacheEpoch &&
          userEpoch == (_userInvalidationEpochs[profile.id] ?? 0)) {
        cacheUser(profile);
      }
      return profile;
    } on UserApiClientApiFailure catch (error) {
      throw FollowActionFailure(message: error.message);
    } on UserApiClientUnknownFailure catch (error) {
      throw UserRepositoryUnknownFailure(cause: error);
    }
  }

  /// Returns accounts followed by [userId].
  Future<List<UserProfile>> getFriends(String userId, {int page = 1}) async =>
      await _loadUsers(() => _userApiClient.getFriends(userId, page: page));

  /// Returns accounts following [userId].
  Future<List<UserProfile>> getFollowers(String userId, {int page = 1}) async =>
      await _loadUsers(() => _userApiClient.getFollowers(userId, page: page));

  Future<List<UserProfile>> _loadUsers(
    Future<List<UserResponse>> Function() fetch,
  ) async {
    final epoch = _cacheEpoch;
    final userEpochs = Map<String, int>.of(_userInvalidationEpochs);
    try {
      return _mapUsers(
        await fetch(),
        shouldCache: (userId) =>
            epoch == _cacheEpoch &&
            (userEpochs[userId] ?? 0) == (_userInvalidationEpochs[userId] ?? 0),
      );
    } on UserApiClientApiFailure catch (error) {
      throw UserRepositoryApiFailure(
        statusCode: error.statusCode,
        message: error.message,
      );
    } on UserApiClientUnknownFailure catch (error) {
      throw UserRepositoryUnknownFailure(cause: error);
    }
  }

  UserProfile _mapUser(UserResponse response) => UserProfile(
    id: response.id,
    name: response.name,
    screenName: response.screenName,
    avatarUrl: response.avatarUrl,
    description: response.description,
    location: response.location,
    url: response.url,
    protected: response.protected,
    following: response.following,
    followersCount: response.followersCount,
    friendsCount: response.friendsCount,
    favoritesCount: response.favoritesCount,
    statusesCount: response.statusesCount,
    gender: response.gender,
    photoCount: response.photoCount,
    createdAt: response.createdAt,
    birthday: response.birthday,
  );

  List<UserProfile> _mapUsers(
    List<UserResponse> users, {
    required bool Function(String userId) shouldCache,
  }) => users
      .map((response) {
        final user = _mapUser(response);
        if (shouldCache(user.id)) cacheUser(user);
        return user;
      })
      .toList(growable: false);
}
