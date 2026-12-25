import 'package:fanfou/fanfou.dart' as fanfou;
import 'package:fanfou_error_parser/fanfou_error_parser.dart';
import 'package:user_api_client/src/exceptions/exceptions.dart';
import 'package:user_api_client/src/models/models.dart';

/// Creates a Fanfou client scoped to the active account.
typedef UserClientFactory = Future<fanfou.FanfouClient> Function();

/// Typed data client for Fanfou user endpoints.
class UserApiClient {
  /// Creates a user API client.
  factory UserApiClient({required UserClientFactory clientFactory}) {
    return UserApiClient._(clientFactory);
  }

  UserApiClient._(this._clientFactory);

  /// Number of users requested per following or followers page.
  static const relationPageSize = 60;

  final UserClientFactory _clientFactory;

  /// Returns unread notification counters for the active account.
  Future<NotificationCountsResponse> getNotificationCounts() {
    return _withClient((client) async {
      final counts = await client.account.notification();
      return NotificationCountsResponse(
        mentions: counts.mentions,
        directMessages: counts.directMessages,
        friendRequests: counts.friendRequests,
      );
    });
  }

  /// Returns the user identified by [userId].
  Future<UserResponse> getUser(String userId) async {
    if (userId.trim().isEmpty) {
      throw ArgumentError.value(userId, 'userId', 'Must not be empty.');
    }
    return await _withClient((client) async {
      final user = await client.users.show(id: userId, format: 'html');
      return _mapUser(user);
    });
  }

  /// Whether [userId] follows [targetUserId].
  Future<bool> isFollowing({
    required String userId,
    required String targetUserId,
  }) async {
    if (userId.trim().isEmpty) throw ArgumentError.value(userId, 'userId');
    if (targetUserId.trim().isEmpty) {
      throw ArgumentError.value(targetUserId, 'targetUserId');
    }
    return await _withClient(
      (client) => client.friendships.exists(userA: userId, userB: targetUserId),
    );
  }

  /// Follows or unfollows a user and returns the confirmed following status.
  Future<bool> setFollowing(String userId, {required bool following}) async {
    if (userId.trim().isEmpty) throw ArgumentError.value(userId, 'userId');
    return await _withClient((client) async {
      final user = following
          ? await client.friendships.create(userId)
          : await client.friendships.destroy(userId);
      return user.following ?? following;
    });
  }

  /// Whether the authenticated account has blocked [userId].
  Future<bool> isBlocked(String userId) async {
    if (userId.trim().isEmpty) throw ArgumentError.value(userId, 'userId');
    return await _withClient((client) async {
      try {
        await client.blocks.exists(userId, mode: 'lite');
        return true;
      } on fanfou.FanfouApiException catch (error) {
        if (error.statusCode == 404) return false;
        rethrow;
      }
    });
  }

  /// Blocks or unblocks a user and returns the requested state.
  Future<bool> setBlocked(String userId, {required bool blocked}) async {
    if (userId.trim().isEmpty) throw ArgumentError.value(userId, 'userId');
    return await _withClient((client) async {
      if (blocked) {
        await client.blocks.create(userId, mode: 'lite');
      } else {
        await client.blocks.destroy(userId, mode: 'lite');
      }
      return blocked;
    });
  }

  /// Returns users blocked by the authenticated account.
  Future<List<UserResponse>> getBlockedUsers({int page = 1}) async {
    if (page < 1) throw ArgumentError.value(page, 'page');
    return await _withClient((client) async {
      final users = await client.blocks.blocking(
        count: relationPageSize,
        page: page,
      );
      return users.map(_mapUser).toList(growable: false);
    });
  }

  /// Removes a user from the authenticated account's blacklist.
  Future<UserResponse> removeBlockedUser(String userId) async {
    if (userId.trim().isEmpty) throw ArgumentError.value(userId, 'userId');
    return await _withClient(
      (client) async =>
          _mapUser(await client.blocks.destroy(userId, mode: 'lite')),
    );
  }

  /// Returns incoming follow requests for the active account.
  Future<List<UserResponse>> getFollowRequests({int page = 1}) async {
    if (page < 1) throw ArgumentError.value(page, 'page');
    return await _withClient((client) async {
      final users = await client.friendships.requests(
        count: relationPageSize,
        page: page,
        format: 'html',
      );
      return users.map(_mapUser).toList(growable: false);
    });
  }

  /// Accepts an incoming follow request.
  Future<UserResponse> acceptFollowRequest(String userId) =>
      _resolveFollowRequest(userId, accept: true);

  /// Ignores an incoming follow request.
  Future<UserResponse> ignoreFollowRequest(String userId) =>
      _resolveFollowRequest(userId, accept: false);

  Future<UserResponse> _resolveFollowRequest(
    String userId, {
    required bool accept,
  }) async {
    if (userId.trim().isEmpty) throw ArgumentError.value(userId, 'userId');
    return await _withClient((client) async {
      final user = accept
          ? await client.friendships.accept(userId, format: 'html')
          : await client.friendships.deny(userId, format: 'html');
      return _mapUser(user);
    });
  }

  /// Returns accounts followed by [userId].
  Future<List<UserResponse>> getFriends(String userId, {int page = 1}) =>
      _getRelations(userId, page: page, followers: false);

  /// Returns accounts following [userId].
  Future<List<UserResponse>> getFollowers(String userId, {int page = 1}) =>
      _getRelations(userId, page: page, followers: true);

  Future<List<UserResponse>> _getRelations(
    String userId, {
    required int page,
    required bool followers,
  }) async {
    if (userId.trim().isEmpty) throw ArgumentError.value(userId, 'userId');
    if (page < 1) throw ArgumentError.value(page, 'page');
    return await _withClient((client) async {
      final users = followers
          ? await client.users.followers(
              id: userId,
              count: relationPageSize,
              page: page,
              format: 'html',
            )
          : await client.users.friends(
              id: userId,
              count: relationPageSize,
              page: page,
              format: 'html',
            );
      return users.map(_mapUser).toList(growable: false);
    });
  }

  Future<T> _withClient<T>(
    Future<T> Function(fanfou.FanfouClient client) action,
  ) async {
    final fanfou.FanfouClient client;
    try {
      client = await _clientFactory();
    } on Object {
      throw const UserApiClientUnknownFailure();
    }
    try {
      return await action(client);
    } on fanfou.FanfouApiException catch (error) {
      throw UserApiClientApiFailure(
        statusCode: error.statusCode,
        message: parseFanfouApiError(error.body),
      );
    } on UserApiClientFailure {
      rethrow;
    } on Object {
      throw const UserApiClientUnknownFailure();
    } finally {
      client.close();
    }
  }

  UserResponse _mapUser(fanfou.User user) => UserResponse(
    id: user.id,
    name: user.name,
    screenName: user.screenName,
    avatarUrl: user.profileImageUrlLarge ?? user.profileImageUrl,
    description: user.description,
    location: user.location,
    url: user.url,
    protected: user.protected,
    following: user.following,
    followersCount: user.followersCount,
    friendsCount: user.friendsCount,
    favoritesCount: user.favouritesCount,
    statusesCount: user.statusesCount,
    gender: user.gender,
    photoCount: user.photoCount,
    createdAt: user.createdAt,
    birthday: user.birthday,
  );
}
