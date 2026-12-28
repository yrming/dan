import 'package:fanfou_user/fanfou_user.dart';
import 'package:test/test.dart';

void main() {
  group(FanfouUser, () {
    test('supports value equality across all fields', () {
      expect(_fullUser, equals(_fullUserCopy));
      expect(
        _fullUser,
        isNot(equals(_fullUser.copyWithFollowing(following: false))),
      );
    });

    test('does not expose user identity fields in toString', () {
      final rendered = _fullUser.toString();

      expect(rendered, isNot(contains(_fullUser.id)));
      expect(rendered, isNot(contains(_fullUser.name)));
      expect(rendered, isNot(contains(_fullUser.screenName)));
    });

    group('copyWithFollowing', () {
      test('updates following while preserving all other fields', () {
        final updated = _fullUser.copyWithFollowing(following: false);

        expect(updated.following, isFalse);
        expect(updated.id, _fullUser.id);
        expect(updated.name, _fullUser.name);
        expect(updated.screenName, _fullUser.screenName);
        expect(updated.avatarUrl, _fullUser.avatarUrl);
        expect(updated.description, _fullUser.description);
        expect(updated.location, _fullUser.location);
        expect(updated.url, _fullUser.url);
        expect(updated.protected, _fullUser.protected);
        expect(updated.followersCount, _fullUser.followersCount);
        expect(updated.friendsCount, _fullUser.friendsCount);
        expect(updated.favoritesCount, _fullUser.favoritesCount);
        expect(updated.statusesCount, _fullUser.statusesCount);
        expect(updated.gender, _fullUser.gender);
        expect(updated.photoCount, _fullUser.photoCount);
        expect(updated.createdAt, _fullUser.createdAt);
        expect(updated.birthday, _fullUser.birthday);
      });
    });

    group('mergeWith', () {
      test('retains non-empty and non-null fallback fields when omitted', () {
        const partial = FanfouUser(
          id: 'user-1',
          name: '',
          screenName: 'screen_1',
        );

        final merged = partial.mergeWith(_fullUser);

        expect(merged, equals(_fullUser));
      });

      test('overrides fallback fields when newer values are supplied', () {
        const newer = FanfouUser(
          id: 'user-1',
          name: '新昵称',
          screenName: 'new_screen',
          avatarUrl: 'https://example.com/new.png',
          followersCount: 99,
        );

        final merged = newer.mergeWith(_fullUser);

        expect(merged.name, '新昵称');
        expect(merged.screenName, 'new_screen');
        expect(merged.avatarUrl, 'https://example.com/new.png');
        expect(merged.followersCount, 99);
        expect(merged.description, _fullUser.description);
        expect(merged.birthday, _fullUser.birthday);
      });
    });

    group('JSON serialization', () {
      test('round-trips all 17 fields through toJson and tryFromJson', () {
        final json = _fullUser.toJson();

        expect(FanfouUser.tryFromJson(json), equals(_fullUser));
      });

      test('decodes minimal user summaries without optional fields', () {
        const minimal = FanfouUser(id: 'u-2', name: '', screenName: 'screen_2');

        expect(
          FanfouUser.tryFromJson(const {
            'id': 'u-2',
            'name': '',
            'screenName': 'screen_2',
          }),
          equals(minimal),
        );
      });

      test('returns null when required fields are missing or mistyped', () {
        expect(FanfouUser.tryFromJson(const {'id': 'u-1'}), isNull);
        expect(
          FanfouUser.tryFromJson(const {
            'id': 'u-1',
            'name': 'n',
            'screenName': 's',
            'followersCount': 'not-an-int',
          }),
          isNull,
        );
      });
    });
  });
}

const _fullUser = FanfouUser(
  id: 'user-1',
  name: '用户一',
  screenName: 'screen_1',
  avatarUrl: 'https://example.com/avatar.png',
  description: '个人简介',
  location: '北京',
  url: 'https://example.com',
  protected: false,
  following: true,
  followersCount: 12,
  friendsCount: 34,
  favoritesCount: 56,
  statusesCount: 78,
  gender: '男',
  photoCount: 9,
  createdAt: 'Tue Apr 03 01:13:38 +0000 2012',
  birthday: '1990-01-01',
);

const _fullUserCopy = FanfouUser(
  id: 'user-1',
  name: '用户一',
  screenName: 'screen_1',
  avatarUrl: 'https://example.com/avatar.png',
  description: '个人简介',
  location: '北京',
  url: 'https://example.com',
  protected: false,
  following: true,
  followersCount: 12,
  friendsCount: 34,
  favoritesCount: 56,
  statusesCount: 78,
  gender: '男',
  photoCount: 9,
  createdAt: 'Tue Apr 03 01:13:38 +0000 2012',
  birthday: '1990-01-01',
);
