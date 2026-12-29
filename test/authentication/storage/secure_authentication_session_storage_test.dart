import 'dart:convert';

import 'package:authentication_repository/authentication_repository.dart';
import 'package:dan/authentication/authentication.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockSharedPreferencesAsync extends Mock
    implements SharedPreferencesAsync;

class _MockFlutterSecureStorage extends Mock implements FlutterSecureStorage;

void main() {
  group(SecureAuthenticationSessionStorage, () {
    late SharedPreferencesAsync preferences;
    late FlutterSecureStorage secureStorage;
    late String? storedMetadata;
    late bool? initializedMarker;
    late String? storedSecrets;
    late List<String> operations;
    late SecureAuthenticationSessionStorage subject;

    setUp(() {
      preferences = _MockSharedPreferencesAsync();
      secureStorage = _MockFlutterSecureStorage();
      storedMetadata = null;
      initializedMarker = null;
      storedSecrets = null;
      operations = <String>[];

      when(() => preferences.getString(any())).thenAnswer((invocation) async {
        final key = invocation.positionalArguments.first as String;
        operations.add('prefs:read:$key');
        return key == _stateKey ? storedMetadata : null;
      });
      when(() => preferences.setString(any(), any()))
          .thenAnswer((invocation) async {
            final key = invocation.positionalArguments.first as String;
            final value = invocation.positionalArguments[1] as String;
            operations.add('prefs:write:$key');
            if (key == _stateKey) {
              storedMetadata = value;
            }
          });
      when(() => preferences.remove(any())).thenAnswer((invocation) async {
        final key = invocation.positionalArguments.first as String;
        operations.add('prefs:delete:$key');
        if (key == _stateKey) {
          storedMetadata = null;
        }
      });
      when(() => preferences.getBool(any())).thenAnswer((invocation) async {
        final key = invocation.positionalArguments.first as String;
        operations.add('prefs:readBool:$key');
        return key == _initializedKey ? initializedMarker : null;
      });
      when(() => preferences.setBool(any(), any()))
          .thenAnswer((invocation) async {
            final key = invocation.positionalArguments.first as String;
            final value = invocation.positionalArguments[1] as bool;
            operations.add('prefs:writeBool:$key:$value');
            if (key == _initializedKey) {
              initializedMarker = value;
            }
          });

      when(() => secureStorage.read(key: any(named: 'key')))
          .thenAnswer((invocation) async {
            final key = invocation.namedArguments[#key] as String;
            operations.add('secure:read:$key');
            return key == _sessionsKey ? storedSecrets : null;
          });
      when(
        () => secureStorage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenAnswer((invocation) async {
        final key = invocation.namedArguments[#key] as String;
        final value = invocation.namedArguments[#value] as String?;
        operations.add('secure:write:$key');
        if (key == _sessionsKey) {
          storedSecrets = value;
        }
      });
      when(() => secureStorage.delete(key: any(named: 'key')))
          .thenAnswer((invocation) async {
            final key = invocation.namedArguments[#key] as String;
            operations.add('secure:delete:$key');
            if (key == _sessionsKey) {
              storedSecrets = null;
            }
          });

      subject = SecureAuthenticationSessionStorage(
        preferences: preferences,
        secureStorage: secureStorage,
        clearSecretsOnFreshInstall: false,
      );
    });

    group('upsertAccount and read', () {
      test(
        'stores non-sensitive v2 metadata in preferences and tokens in secure '
        'storage',
        () async {
          await subject.upsertAccount(account: _account1, session: _session1);

          final metadata = _decodeJson(storedMetadata!);
          final accounts = metadata['accounts']! as List<Object?>;
          final storedAccount = accounts.single! as Map<String, Object?>;
          expect(metadata['version'], 2);
          expect(storedAccount['id'], _account1.id);
          expect(storedAccount['name'], _account1.name);
          expect(storedAccount['screenName'], _account1.screenName);
          expect(storedAccount['birthday'], _account1.birthday);
          expect(storedAccount, isNot(contains('token')));
          expect(storedAccount, isNot(contains('tokenSecret')));

          final secrets = _decodeJson(storedSecrets!);
          expect(secrets['version'], 1);
          final sessions = secrets['sessions']! as Map<String, Object?>;
          expect(sessions[_account1.id], {
            'token': _session1.token,
            'tokenSecret': _session1.tokenSecret,
          });

          // Secrets must be written before metadata.
          expect(
            operations.indexOf('secure:write:$_sessionsKey'),
            lessThan(operations.indexOf('prefs:write:$_stateKey')),
          );

          expect(await subject.readAccounts(), [_account1]);
          final session = await subject.readSession(_account1.id);
          expect(session?.token, _session1.token);
          expect(session?.tokenSecret, _session1.tokenSecret);
        },
      );

      test(
        'leaves metadata untouched when secure storage write fails',
        () async {
          final failure = PlatformException(code: 'write_failed');
          when(
            () => secureStorage.write(
              key: _sessionsKey,
              value: any(named: 'value'),
            ),
          ).thenThrow(failure);

          await expectLater(
            subject.upsertAccount(account: _account1, session: _session1),
            throwsA(same(failure)),
          );

          expect(storedMetadata, isNull);
          verifyNever(() => preferences.setString(_stateKey, any()));
        },
      );

      test(
        'caches sessions in memory across repeated readSession calls',
        () async {
          storedMetadata = _v2MetadataJson(
            accounts: [_account1],
            activeAccountId: _account1.id,
          );
          storedSecrets = _secretsJson({_account1.id: _session1});

          final first = await subject.readSession(_account1.id);
          final second = await subject.readSession(_account1.id);
          final third = await subject.readSession(_account1.id);

          expect(first?.token, _session1.token);
          expect(second?.token, _session1.token);
          expect(third?.token, _session1.token);
          verify(() => secureStorage.read(key: _sessionsKey)).called(1);
          verify(() => preferences.getString(_stateKey)).called(1);
        },
      );

      test(
        'deletes account metadata and secret while keeping other accounts',
        () async {
          await subject.upsertAccount(account: _account1, session: _session1);
          await subject.upsertAccount(account: _account2, session: _session2);
          await subject.setActiveAccountId(_account1.id);
          operations.clear();

          await subject.deleteAccount(_account1.id);

          // Secrets must be updated before metadata is written.
          expect(
            operations.indexOf('secure:write:$_sessionsKey'),
            lessThan(operations.indexOf('prefs:write:$_stateKey')),
          );
          expect(await subject.readAccounts(), [_account2]);
          expect(await subject.readActiveAccountId(), isNull);
          expect(await subject.readSession(_account1.id), isNull);
          expect(
            (await subject.readSession(_account2.id))?.token,
            _session2.token,
          );

          operations.clear();
          await subject.deleteAccount(_account2.id);

          expect(
            operations.indexOf('secure:delete:$_sessionsKey'),
            lessThan(operations.indexOf('prefs:delete:$_stateKey')),
          );
          expect(storedMetadata, isNull);
          expect(storedSecrets, isNull);
        },
      );

      test('leaves metadata untouched when secure storage fails during '
          'deleteAccount', () async {
        await subject.upsertAccount(account: _account1, session: _session1);
        await subject.setActiveAccountId(_account1.id);
        final metadataBefore = storedMetadata;
        final secretsBefore = storedSecrets;
        final failure = PlatformException(code: 'delete_failed');
        when(() => secureStorage.delete(key: _sessionsKey)).thenThrow(failure);

        await expectLater(
          subject.deleteAccount(_account1.id),
          throwsA(same(failure)),
        );

        expect(storedMetadata, metadataBefore);
        expect(storedSecrets, secretsBefore);
        expect(await subject.readAccounts(), [_account1]);
        expect(await subject.readActiveAccountId(), _account1.id);
        expect(
          (await subject.readSession(_account1.id))?.token,
          _session1.token,
        );
      });

      test(
        'rolls back secrets when metadata removal fails during clear',
        () async {
          await subject.upsertAccount(account: _account1, session: _session1);
          final metadataBefore = storedMetadata;
          final failure = StateError('prefs remove failed');
          when(() => preferences.remove(_stateKey)).thenThrow(failure);

          await expectLater(subject.clear(), throwsA(same(failure)));

          expect(storedMetadata, metadataBefore);
          expect(await subject.readAccounts(), [_account1]);
          expect(
            (await subject.readSession(_account1.id))?.token,
            _session1.token,
          );
        },
      );

      test(
        'still clears secrets and metadata when prior secret read fails',
        () async {
          storedMetadata = _v2MetadataJson(
            accounts: [_account1],
            activeAccountId: _account1.id,
          );
          storedSecrets = _secretsJson({_account1.id: _session1});
          when(() => secureStorage.read(key: _sessionsKey))
              .thenThrow(PlatformException(code: 'unreadable'));

          await subject.clear();

          expect(storedMetadata, isNull);
          expect(storedSecrets, isNull);
        },
      );

      test(
        'rolls back secrets when metadata deletion fails during deleteAccount',
        () async {
          await subject.upsertAccount(account: _account1, session: _session1);
          await subject.setActiveAccountId(_account1.id);
          final metadataBefore = storedMetadata;
          final failure = StateError('prefs remove failed');
          when(() => preferences.remove(_stateKey)).thenThrow(failure);

          await expectLater(
            subject.deleteAccount(_account1.id),
            throwsA(same(failure)),
          );

          expect(storedMetadata, metadataBefore);
          expect(await subject.readAccounts(), [_account1]);
          expect(await subject.readActiveAccountId(), _account1.id);
          expect(
            (await subject.readSession(_account1.id))?.token,
            _session1.token,
          );
        },
      );

      test('rolls back secure storage when writing metadata fails during '
          'upsertAccount', () async {
        await subject.upsertAccount(account: _account1, session: _session1);
        final metadataBefore = storedMetadata;
        final secretsBefore = storedSecrets;
        final failure = StateError('prefs_write_failed');
        when(() => preferences.setString(_stateKey, any())).thenThrow(failure);

        await expectLater(
          subject.upsertAccount(account: _account2, session: _session2),
          throwsA(same(failure)),
        );

        expect(storedMetadata, metadataBefore);
        expect(storedSecrets, secretsBefore);
        expect(await subject.readAccounts(), [_account1]);
        expect(await subject.readSession(_account2.id), isNull);
        expect(
          (await subject.readSession(_account1.id))?.token,
          _session1.token,
        );
      });

      test('clear removes both metadata and encrypted sessions', () async {
        await subject.upsertAccount(account: _account1, session: _session1);
        operations.clear();

        await subject.clear();

        expect(
          operations.indexOf('secure:delete:$_sessionsKey'),
          lessThan(operations.indexOf('prefs:delete:$_stateKey')),
        );
        expect(storedMetadata, isNull);
        expect(storedSecrets, isNull);
        expect(await subject.readAccounts(), isEmpty);
        expect(await subject.readSession(_account1.id), isNull);
      });

      test(
        'leaves metadata untouched when secure storage fails during clear',
        () async {
          await subject.upsertAccount(account: _account1, session: _session1);
          final metadataBefore = storedMetadata;
          final secretsBefore = storedSecrets;
          final failure = PlatformException(code: 'clear_failed');
          when(() => secureStorage.delete(key: _sessionsKey))
              .thenThrow(failure);

          await expectLater(subject.clear(), throwsA(same(failure)));

          expect(storedMetadata, metadataBefore);
          expect(storedSecrets, secretsBefore);
          expect(await subject.readAccounts(), [_account1]);
          expect(
            (await subject.readSession(_account1.id))?.token,
            _session1.token,
          );
        },
      );
    });

    group('v1 plaintext migration', () {
      test(
        'migrates legacy v1 plaintext accounts into v2 metadata and encrypted '
        'sessions',
        () async {
          storedMetadata = _v1LegacyJson(
            accounts: [(_account1, _session1), (_account2, _session2)],
            activeAccountId: _account2.id,
          );

          final accounts = await subject.readAccounts();

          expect(accounts, [_account1, _account2]);
          expect(await subject.readActiveAccountId(), _account2.id);
          expect(
            (await subject.readSession(_account1.id))?.token,
            _session1.token,
          );
          expect(
            (await subject.readSession(_account2.id))?.tokenSecret,
            _session2.tokenSecret,
          );

          // Plaintext tokens are scrubbed from SharedPreferences.
          expect(storedMetadata, isNot(contains(_session1.token)));
          expect(storedMetadata, isNot(contains(_session1.tokenSecret)));
          expect(storedMetadata, isNot(contains(_session2.token)));
          expect(_decodeJson(storedMetadata!)['version'], 2);

          // Encrypted storage holds both sessions.
          final sessions =
              _decodeJson(storedSecrets!)['sessions']! as Map<String, Object?>;
          expect(sessions.keys, containsAll([_account1.id, _account2.id]));
        },
      );

      test(
        'migrates legacy v1 document even when readSession is called first',
        () async {
          storedMetadata = _v1LegacyJson(
            accounts: [(_account1, _session1)],
            activeAccountId: _account1.id,
          );

          final session = await subject.readSession(_account1.id);

          expect(session?.token, _session1.token);
          expect(session?.tokenSecret, _session1.tokenSecret);
          expect(_decodeJson(storedMetadata!)['version'], 2);
          expect(storedMetadata, isNot(contains(_session1.token)));
        },
      );

      test(
        'keeps legacy v1 plaintext intact when writing to secure storage fails',
        () async {
          final originalLegacy = _v1LegacyJson(
            accounts: [(_account1, _session1)],
            activeAccountId: _account1.id,
          );
          storedMetadata = originalLegacy;
          when(
            () => secureStorage.write(
              key: _sessionsKey,
              value: any(named: 'value'),
            ),
          ).thenThrow(PlatformException(code: 'keychain_error'));

          await expectLater(
            subject.readAccounts(),
            throwsA(isA<PlatformException>()),
          );

          expect(storedMetadata, originalLegacy);
          verifyNever(() => preferences.setString(_stateKey, any()));
        },
      );

      test(
        'preserves unsupported future versions and throws StateError',
        () async {
          final futureJson = jsonEncode(<String, Object?>{
            'version': 99,
            'activeAccountId': null,
            'accounts': const <Object?>[],
          });
          storedMetadata = futureJson;

          await expectLater(subject.readAccounts(), throwsStateError);
          expect(storedMetadata, futureJson);
        },
      );
    });

    group('iOS fresh-install cleanup', () {
      setUp(() {
        subject = SecureAuthenticationSessionStorage(
          preferences: preferences,
          secureStorage: secureStorage,
          clearSecretsOnFreshInstall: true,
        );
      });

      test(
        'clears leftover keychain secrets on first launch after reinstall',
        () async {
          storedSecrets = _secretsJson({_account1.id: _session1});

          expect(await subject.readAccounts(), isEmpty);
          expect(await subject.readSession(_account1.id), isNull);
          expect(storedSecrets, isNull);
          expect(initializedMarker, isTrue);
          verify(() => secureStorage.delete(key: _sessionsKey)).called(1);
        },
      );

      test(
        'does not clear keychain secrets when already initialized',
        () async {
          initializedMarker = true;
          storedMetadata = _v2MetadataJson(
            accounts: [_account1],
            activeAccountId: _account1.id,
          );
          storedSecrets = _secretsJson({_account1.id: _session1});

          final session = await subject.readSession(_account1.id);

          expect(session?.token, _session1.token);
          verifyNever(() => secureStorage.delete(key: _sessionsKey));
        },
      );

      test(
        'clears stale keychain then migrates v1 plaintext when upgrading',
        () async {
          storedSecrets = _secretsJson({'stale': _session2});
          storedMetadata = _v1LegacyJson(
            accounts: [(_account1, _session1)],
            activeAccountId: _account1.id,
          );

          final accounts = await subject.readAccounts();

          expect(accounts, [_account1]);
          expect(initializedMarker, isTrue);
          expect(
            (await subject.readSession(_account1.id))?.token,
            _session1.token,
          );
          expect(await subject.readSession('stale'), isNull);
        },
      );
    });

    group('corrupted secure storage recovery', () {
      test(
        'clears secrets and returns null on keystore decryption failure',
        () async {
          storedMetadata = _v2MetadataJson(
            accounts: [_account1],
            activeAccountId: _account1.id,
          );
          when(() => secureStorage.read(key: _sessionsKey)).thenThrow(
            PlatformException(
              code: 'Exception encountered',
              message: 'javax.crypto.AEADBadTagException',
            ),
          );

          expect(await subject.readSession(_account1.id), isNull);
          verify(() => secureStorage.delete(key: _sessionsKey)).called(1);
        },
      );

      test(
        'clears secrets and returns null when secure payload is malformed',
        () async {
          storedMetadata = _v2MetadataJson(
            accounts: [_account1],
            activeAccountId: _account1.id,
          );
          storedSecrets = '{corrupted';

          expect(await subject.readSession(_account1.id), isNull);
          expect(storedSecrets, isNull);
        },
      );

      test('propagates non-corruption platform exceptions', () async {
        storedMetadata = _v2MetadataJson(
          accounts: [_account1],
          activeAccountId: _account1.id,
        );
        final failure = PlatformException(code: 'unavailable');
        when(() => secureStorage.read(key: _sessionsKey)).thenThrow(failure);

        await expectLater(
          subject.readSession(_account1.id),
          throwsA(same(failure)),
        );
        verifyNever(() => secureStorage.delete(key: _sessionsKey));
      });
    });
  });
}

const _stateKey = 'dan.authentication.accounts';
const _sessionsKey = 'dan.authentication.sessions';
const _initializedKey = 'dan.authentication.secure_storage_initialized';

const _account1 = AuthenticatedAccount(
  id: '1',
  name: '用户一',
  screenName: 'user_one',
  avatarUrl: 'https://example.com/1.png',
  description: '简介一',
  location: '北京',
  url: 'https://example.com/1',
  protected: false,
  following: true,
  followersCount: 10,
  friendsCount: 20,
  favoritesCount: 30,
  statusesCount: 40,
  gender: '男',
  photoCount: 5,
  createdAt: 'Tue Apr 03 01:13:38 +0000 2012',
  birthday: '1990-01-01',
);

const _account2 = AuthenticatedAccount(
  id: '2',
  name: '用户二',
  screenName: 'user_two',
  avatarUrl: 'https://example.com/2.png',
);

const _session1 = AuthenticationSession(
  accountId: '1',
  token: 'token-1',
  tokenSecret: 'secret-1',
);

const _session2 = AuthenticationSession(
  accountId: '2',
  token: 'token-2',
  tokenSecret: 'secret-2',
);

Map<String, Object?> _decodeJson(String source) =>
    jsonDecode(source) as Map<String, Object?>;

String _v2MetadataJson({
  required List<AuthenticatedAccount> accounts,
  String? activeAccountId,
}) {
  return jsonEncode(<String, Object?>{
    'version': 2,
    'activeAccountId': activeAccountId,
    'accounts': [
      for (final account in accounts)
        <String, Object?>{
          'id': account.id,
          'name': account.name,
          'screenName': account.screenName,
          'avatarUrl': account.avatarUrl,
          'description': account.description,
          'location': account.location,
          'url': account.url,
          'protected': account.protected,
          'following': account.following,
          'followersCount': account.followersCount,
          'friendsCount': account.friendsCount,
          'favoritesCount': account.favoritesCount,
          'statusesCount': account.statusesCount,
          'gender': account.gender,
          'photoCount': account.photoCount,
          'createdAt': account.createdAt,
          'birthday': account.birthday,
        },
    ],
  });
}

String _v1LegacyJson({
  required List<(AuthenticatedAccount, AuthenticationSession)> accounts,
  String? activeAccountId,
}) {
  return jsonEncode(<String, Object?>{
    'version': 1,
    'activeAccountId': activeAccountId,
    'accounts': [
      for (final (account, session) in accounts)
        <String, Object?>{
          'id': account.id,
          'name': account.name,
          'screenName': account.screenName,
          'avatarUrl': account.avatarUrl,
          'description': account.description,
          'location': account.location,
          'url': account.url,
          'protected': account.protected,
          'following': account.following,
          'followersCount': account.followersCount,
          'friendsCount': account.friendsCount,
          'favoritesCount': account.favoritesCount,
          'statusesCount': account.statusesCount,
          'gender': account.gender,
          'photoCount': account.photoCount,
          'createdAt': account.createdAt,
          'birthday': account.birthday,
          'token': session.token,
          'tokenSecret': session.tokenSecret,
        },
    ],
  });
}

String _secretsJson(Map<String, AuthenticationSession> sessions) {
  return jsonEncode(<String, Object?>{
    'version': 1,
    'sessions': <String, Object?>{
      for (final entry in sessions.entries)
        entry.key: <String, Object?>{
          'token': entry.value.token,
          'tokenSecret': entry.value.tokenSecret,
        },
    },
  });
}
