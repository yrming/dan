import 'package:fanfou/fanfou.dart' as fanfou;
import 'package:fanfou_user/src/fanfou_user.dart';

/// Maps a Fanfou SDK [fanfou.User] payload into a [FanfouUser].
FanfouUser fanfouUserFromSdk(fanfou.User user) => FanfouUser(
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
