import 'package:fanfou/fanfou.dart' as fanfou;
import 'package:fanfou_user/fanfou_user.dart';
import 'package:fanfou_user/fanfou_user_mapper.dart';
import 'package:test/test.dart';

void main() {
  group('fanfouUserFromSdk', () {
    test('maps all 17 fields and prefers the large avatar URL', () {
      final sdkUser = fanfou.User(
        id: 'user-1',
        name: '用户一',
        screenName: 'screen_1',
        profileImageUrl: 'https://example.com/small.png',
        profileImageUrlLarge: 'https://example.com/large.png',
        description: '个人简介',
        location: '北京',
        url: 'https://example.com',
        protected: true,
        following: false,
        followersCount: 12,
        friendsCount: 34,
        favouritesCount: 56,
        statusesCount: 78,
        gender: '女',
        photoCount: 9,
        createdAt: 'Tue Apr 03 01:13:38 +0000 2012',
        birthday: '1990-01-01',
      );

      expect(
        fanfouUserFromSdk(sdkUser),
        equals(
          const FanfouUser(
            id: 'user-1',
            name: '用户一',
            screenName: 'screen_1',
            avatarUrl: 'https://example.com/large.png',
            description: '个人简介',
            location: '北京',
            url: 'https://example.com',
            protected: true,
            following: false,
            followersCount: 12,
            friendsCount: 34,
            favoritesCount: 56,
            statusesCount: 78,
            gender: '女',
            photoCount: 9,
            createdAt: 'Tue Apr 03 01:13:38 +0000 2012',
            birthday: '1990-01-01',
          ),
        ),
      );
    });

    test('falls back to profileImageUrl when profileImageUrlLarge is null', () {
      final sdkUser = fanfou.User(
        id: 'user-2',
        name: '用户二',
        screenName: 'screen_2',
        profileImageUrl: 'https://example.com/small.png',
      );

      expect(
        fanfouUserFromSdk(sdkUser).avatarUrl,
        'https://example.com/small.png',
      );
    });
  });
}
