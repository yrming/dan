import 'package:equatable/equatable.dart';

/// Canonical domain model for a Fanfou user shared across repository packages.
final class FanfouUser extends Equatable {
  /// Creates a Fanfou user model.
  const FanfouUser({
    required this.id,
    required this.name,
    required this.screenName,
    this.avatarUrl,
    this.description,
    this.location,
    this.url,
    this.protected,
    this.following,
    this.followersCount,
    this.friendsCount,
    this.favoritesCount,
    this.statusesCount,
    this.gender,
    this.photoCount,
    this.createdAt,
    this.birthday,
  });

  /// Stable Fanfou user identifier.
  final String id;

  /// Display name.
  final String name;

  /// Fanfou screen name.
  final String screenName;

  /// Preferred avatar URL, when available.
  final String? avatarUrl;

  /// User biography.
  final String? description;

  /// User-provided location.
  final String? location;

  /// User-provided website URL.
  final String? url;

  /// Whether the account is protected, as returned by Fanfou.
  final bool? protected;

  /// Whether the active account follows this user, as returned by Fanfou.
  final bool? following;

  /// Number of followers.
  final int? followersCount;

  /// Number of followed accounts.
  final int? friendsCount;

  /// Number of favorited statuses.
  final int? favoritesCount;

  /// Number of published statuses.
  final int? statusesCount;

  /// User-provided gender.
  final String? gender;

  /// Number of published photos.
  final int? photoCount;

  /// Account creation time as returned by Fanfou.
  final String? createdAt;

  /// User-provided birthday.
  final String? birthday;

  /// Returns a copy of this user with [following] updated.
  FanfouUser copyWithFollowing({required bool following}) => FanfouUser(
    id: id,
    name: name,
    screenName: screenName,
    avatarUrl: avatarUrl,
    description: description,
    location: location,
    url: url,
    protected: protected,
    following: following,
    followersCount: followersCount,
    friendsCount: friendsCount,
    favoritesCount: favoritesCount,
    statusesCount: statusesCount,
    gender: gender,
    photoCount: photoCount,
    createdAt: createdAt,
    birthday: birthday,
  );

  /// Merges this user over [fallback], retaining non-empty / non-null fields
  /// from [fallback] when this summary omits them.
  FanfouUser mergeWith(FanfouUser fallback) => FanfouUser(
    id: id,
    name: name.isEmpty ? fallback.name : name,
    screenName: screenName.isEmpty ? fallback.screenName : screenName,
    avatarUrl: avatarUrl ?? fallback.avatarUrl,
    description: description ?? fallback.description,
    location: location ?? fallback.location,
    url: url ?? fallback.url,
    protected: protected ?? fallback.protected,
    following: following ?? fallback.following,
    followersCount: followersCount ?? fallback.followersCount,
    friendsCount: friendsCount ?? fallback.friendsCount,
    favoritesCount: favoritesCount ?? fallback.favoritesCount,
    statusesCount: statusesCount ?? fallback.statusesCount,
    gender: gender ?? fallback.gender,
    photoCount: photoCount ?? fallback.photoCount,
    createdAt: createdAt ?? fallback.createdAt,
    birthday: birthday ?? fallback.birthday,
  );

  /// Decodes a [FanfouUser] from a camelCase JSON map.
  ///
  /// Returns `null` when required fields (`id`, `name`, `screenName`) are
  /// missing or any field has an unexpected runtime type.
  static FanfouUser? tryFromJson(Map<String, Object?> json) {
    final id = json['id'];
    final name = json['name'];
    final screenName = json['screenName'];
    final avatarUrl = json['avatarUrl'];
    final description = json['description'];
    final location = json['location'];
    final url = json['url'];
    final protected = json['protected'];
    final following = json['following'];
    final followersCount = json['followersCount'];
    final friendsCount = json['friendsCount'];
    final favoritesCount = json['favoritesCount'];
    final statusesCount = json['statusesCount'];
    final gender = json['gender'];
    final photoCount = json['photoCount'];
    final createdAt = json['createdAt'];
    final birthday = json['birthday'];

    if (id is! String ||
        name is! String ||
        screenName is! String ||
        (avatarUrl != null && avatarUrl is! String) ||
        (description != null && description is! String) ||
        (location != null && location is! String) ||
        (url != null && url is! String) ||
        (protected != null && protected is! bool) ||
        (following != null && following is! bool) ||
        (followersCount != null && followersCount is! int) ||
        (friendsCount != null && friendsCount is! int) ||
        (favoritesCount != null && favoritesCount is! int) ||
        (statusesCount != null && statusesCount is! int) ||
        (gender != null && gender is! String) ||
        (photoCount != null && photoCount is! int) ||
        (createdAt != null && createdAt is! String) ||
        (birthday != null && birthday is! String)) {
      return null;
    }

    return FanfouUser(
      id: id,
      name: name,
      screenName: screenName,
      avatarUrl: avatarUrl as String?,
      description: description as String?,
      location: location as String?,
      url: url as String?,
      protected: protected as bool?,
      following: following as bool?,
      followersCount: followersCount as int?,
      friendsCount: friendsCount as int?,
      favoritesCount: favoritesCount as int?,
      statusesCount: statusesCount as int?,
      gender: gender as String?,
      photoCount: photoCount as int?,
      createdAt: createdAt as String?,
      birthday: birthday as String?,
    );
  }

  /// Encodes this user's non-sensitive fields into a camelCase JSON map.
  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'screenName': screenName,
    'avatarUrl': avatarUrl,
    'description': description,
    'location': location,
    'url': url,
    'protected': protected,
    'following': following,
    'followersCount': followersCount,
    'friendsCount': friendsCount,
    'favoritesCount': favoritesCount,
    'statusesCount': statusesCount,
    'gender': gender,
    'photoCount': photoCount,
    'createdAt': createdAt,
    'birthday': birthday,
  };

  @override
  List<Object?> get props => [
    id,
    name,
    screenName,
    avatarUrl,
    description,
    location,
    url,
    protected,
    following,
    followersCount,
    friendsCount,
    favoritesCount,
    statusesCount,
    gender,
    photoCount,
    createdAt,
    birthday,
  ];

  @override
  bool get stringify => false;
}
