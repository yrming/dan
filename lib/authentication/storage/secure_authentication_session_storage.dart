import 'dart:async';
import 'dart:convert';

import 'package:authentication_repository/authentication_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stores non-sensitive account metadata in [SharedPreferencesAsync] and OAuth
/// credentials in [FlutterSecureStorage] (iOS Keychain / Android Keystore).
///
/// Automatically migrates legacy v1 plaintext single-document data in
/// `dan.authentication.accounts` into v2 metadata plus encrypted session
/// storage without signing out existing users.
final class SecureAuthenticationSessionStorage
    implements AuthenticationSessionStorage {
  /// Creates a split secure authentication session storage adapter.
  ///
  /// Custom [preferences], [secureStorage], and [clearSecretsOnFreshInstall]
  /// values can be injected for testing.
  new({
    SharedPreferencesAsync? preferences,
    FlutterSecureStorage? secureStorage,
    bool? clearSecretsOnFreshInstall,
  }) : _preferences = preferences ?? SharedPreferencesAsync(),
       _secureStorage = secureStorage ?? defaultSecureStorage,
       _clearSecretsOnFreshInstall =
           clearSecretsOnFreshInstall ??
           (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

  /// Default platform options for OAuth credential encryption.
  ///
  /// - iOS: Keychain item accessible after first unlock, bound to this device
  ///   only (excluded from backups and device migrations), no UI prompt.
  /// - Android: AES-GCM with RSA-OAEP key wrapping in Android Keystore and
  ///   automatic reset on corrupted keystore keys.
  static const FlutterSecureStorage defaultSecureStorage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  static const _legacyStorageVersion = 1;
  static const _storageVersion = 2;
  static const _sessionsStorageVersion = 1;
  static const _stateKey = 'dan.authentication.accounts';
  static const _sessionsKey = 'dan.authentication.sessions';
  static const _initializedKey =
      'dan.authentication.secure_storage_initialized';

  final SharedPreferencesAsync _preferences;
  final FlutterSecureStorage _secureStorage;
  final bool _clearSecretsOnFreshInstall;

  Future<void> _operationQueue = Future<void>.value();
  bool _initialized = false;
  bool _legacyMigrationChecked = false;
  Map<String, AuthenticationSession>? _cachedSessions;

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _operationQueue = _operationQueue.then((_) async {
      try {
        completer.complete(await action());
      } on Object catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  @override
  Future<List<AuthenticatedAccount>> readAccounts() => _enqueue(() async {
    await _ensureInitialized();
    final state = await _readMetadataState();
    return List<AuthenticatedAccount>.unmodifiable(state.accounts);
  });

  @override
  Future<String?> readActiveAccountId() => _enqueue(() async {
    await _ensureInitialized();
    return (await _readMetadataState()).activeAccountId;
  });

  @override
  Future<AuthenticationSession?> readSession(String accountId) =>
      _enqueue(() async {
        _validateAccountId(accountId);
        await _ensureInitialized();
        if (!_legacyMigrationChecked) {
          await _readMetadataState();
        }
        final sessions = await _readSessions();
        return sessions[accountId];
      });

  @override
  Future<void> upsertAccount({
    required AuthenticatedAccount account,
    required AuthenticationSession session,
  }) => _enqueue(() async {
    if (!_isValidAccount(account)) {
      throw ArgumentError('Account metadata is incomplete.');
    }
    if (!session.isValid || account.id != session.accountId) {
      throw ArgumentError('The account and session do not match.');
    }

    await _ensureInitialized();
    final state = await _readMetadataState();
    final previousSessions = Map<String, AuthenticationSession>.of(
      await _readSessions(),
    );
    final sessions = Map<String, AuthenticationSession>.of(previousSessions)
      ..[account.id] = session;

    // Persist secrets before metadata so a secure-storage failure never leaves
    // an account entry without credentials.
    await _writeSessions(sessions);

    final accounts = List<AuthenticatedAccount>.of(state.accounts);
    final index = accounts.indexWhere(
      (candidate) => candidate.id == account.id,
    );
    if (index == -1) {
      accounts.add(account);
    } else {
      accounts[index] = account;
    }

    try {
      await _writeMetadataState(
        _StoredMetadataState(
          activeAccountId: state.activeAccountId,
          accounts: accounts,
        ),
      );
    } on Object {
      try {
        await _writeSessions(previousSessions);
      } on Object {
        // Preserve the original metadata write failure.
      }
      rethrow;
    }
  });

  @override
  Future<void> setActiveAccountId(String? accountId) => _enqueue(() async {
    await _ensureInitialized();
    final state = await _readMetadataState();
    if (accountId != null) {
      _validateAccountId(accountId);
      final isStored = state.accounts.any(
        (candidate) => candidate.id == accountId,
      );
      if (!isStored) {
        throw StateError('The active account is not stored.');
      }
    }

    await _writeMetadataState(
      _StoredMetadataState(
        activeAccountId: accountId,
        accounts: state.accounts,
      ),
    );
  });

  @override
  Future<void> deleteAccount(String accountId) => _enqueue(() async {
    _validateAccountId(accountId);
    await _ensureInitialized();
    final state = await _readMetadataState();
    final previousSessions = Map<String, AuthenticationSession>.of(
      await _readSessions(),
    );
    final sessions = Map<String, AuthenticationSession>.of(previousSessions)
      ..remove(accountId);

    final accounts = state.accounts
        .where((candidate) => candidate.id != accountId)
        .toList(growable: false);
    final activeAccountId = state.activeAccountId == accountId
        ? null
        : state.activeAccountId;

    // Delete or update secrets before metadata so a secure-storage failure
    // never drops the account on disk while leaving its token in the keychain.
    await _writeSessions(sessions);
    try {
      await _writeMetadataState(
        _StoredMetadataState(
          activeAccountId: activeAccountId,
          accounts: accounts,
        ),
      );
    } on Object {
      try {
        await _writeSessions(previousSessions);
      } on Object {
        // Preserve the original metadata write failure.
      }
      rethrow;
    }
  });

  @override
  Future<void> clear() => _enqueue(() async {
    await _ensureInitialized();
    Map<String, AuthenticationSession>? previousSessions;
    try {
      previousSessions = Map<String, AuthenticationSession>.of(
        await _readSessions(),
      );
    } on Object {
      // Do not block clearing secrets if existing keystore contents are
      // unreadable.
    }

    try {
      await _deleteSecrets();
    } on Object {
      _cachedSessions = null;
      rethrow;
    }
    _cachedSessions = <String, AuthenticationSession>{};

    try {
      await _preferences.remove(_stateKey);
    } on Object {
      if (previousSessions != null && previousSessions.isNotEmpty) {
        try {
          await _writeSessions(previousSessions);
        } on Object {
          // Preserve the original metadata removal failure.
        }
      }
      rethrow;
    }
    _legacyMigrationChecked = true;
  });

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    if (_clearSecretsOnFreshInstall) {
      final initialized = await _preferences.getBool(_initializedKey);
      if (initialized != true) {
        await _deleteSecretsBestEffort();
        await _preferences.setBool(_initializedKey, true);
      }
    }
    _initialized = true;
  }

  Future<_StoredMetadataState> _readMetadataState() async {
    final source = await _preferences.getString(_stateKey);
    if (source == null) {
      _legacyMigrationChecked = true;
      return const _StoredMetadataState();
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on Object {
      await _preferences.remove(_stateKey);
      _legacyMigrationChecked = true;
      return const _StoredMetadataState();
    }
    if (decoded is! Map<String, Object?>) {
      await _preferences.remove(_stateKey);
      _legacyMigrationChecked = true;
      return const _StoredMetadataState();
    }

    final version = decoded['version'];
    if (version == _legacyStorageVersion) {
      return await _migrateLegacyState(decoded);
    }
    if (version != _storageVersion) {
      throw StateError('Unsupported authentication storage version.');
    }

    _legacyMigrationChecked = true;
    final rawActiveAccountId = decoded['activeAccountId'];
    final rawAccounts = decoded['accounts'];
    if ((rawActiveAccountId != null && rawActiveAccountId is! String) ||
        rawAccounts is! List<Object?>) {
      await _preferences.remove(_stateKey);
      return const _StoredMetadataState();
    }

    var repaired = false;
    final accountIds = <String>{};
    final accounts = <AuthenticatedAccount>[];
    for (final rawAccount in rawAccounts) {
      if (rawAccount is! Map<String, Object?>) {
        repaired = true;
        continue;
      }
      final account = AuthenticatedAccount.tryFromJson(rawAccount);
      if (account == null ||
          !_isValidAccount(account) ||
          !accountIds.add(account.id)) {
        repaired = true;
        continue;
      }
      accounts.add(account);
    }

    final activeAccountId = rawActiveAccountId as String?;
    final normalizedActiveAccountId =
        activeAccountId != null && accountIds.contains(activeAccountId)
        ? activeAccountId
        : null;
    if (normalizedActiveAccountId != activeAccountId) {
      repaired = true;
    }

    final state = _StoredMetadataState(
      activeAccountId: normalizedActiveAccountId,
      accounts: accounts,
    );
    if (repaired) {
      await _writeMetadataState(state);
    }
    return state;
  }

  /// Migrates a v1 plaintext single-document state into v2 metadata plus
  /// encrypted session storage.
  ///
  /// Secrets are written before scrubbing v1 plaintext so a secure-storage
  /// failure never loses existing credentials.
  Future<_StoredMetadataState> _migrateLegacyState(
    Map<String, Object?> decoded,
  ) async {
    final rawActiveAccountId = decoded['activeAccountId'];
    final rawAccounts = decoded['accounts'];
    if ((rawActiveAccountId != null && rawActiveAccountId is! String) ||
        rawAccounts is! List<Object?>) {
      await _preferences.remove(_stateKey);
      _legacyMigrationChecked = true;
      return const _StoredMetadataState();
    }

    final accountIds = <String>{};
    final accounts = <AuthenticatedAccount>[];
    final sessions = <String, AuthenticationSession>{};
    for (final rawAccount in rawAccounts) {
      if (rawAccount is! Map<String, Object?>) continue;
      final account = AuthenticatedAccount.tryFromJson(rawAccount);
      final token = rawAccount['token'];
      final tokenSecret = rawAccount['tokenSecret'];
      if (account == null ||
          !_isValidAccount(account) ||
          token is! String ||
          tokenSecret is! String) {
        continue;
      }
      final session = AuthenticationSession(
        accountId: account.id,
        token: token,
        tokenSecret: tokenSecret,
      );
      if (!session.isValid || !accountIds.add(account.id)) {
        continue;
      }
      accounts.add(account);
      sessions[account.id] = session;
    }

    final activeAccountId = rawActiveAccountId as String?;
    final normalizedActiveAccountId =
        activeAccountId != null && accountIds.contains(activeAccountId)
        ? activeAccountId
        : null;

    final state = _StoredMetadataState(
      activeAccountId: normalizedActiveAccountId,
      accounts: accounts,
    );

    await _writeSessions(sessions);
    await _writeMetadataState(state);
    _legacyMigrationChecked = true;
    return state;
  }

  Future<Map<String, AuthenticationSession>> _readSessions() async {
    final cached = _cachedSessions;
    if (cached != null) return cached;

    final String? source;
    try {
      source = await _secureStorage.read(key: _sessionsKey);
    } on PlatformException catch (error) {
      if (_isCorruptedSecretError(error)) {
        await _deleteSecretsBestEffort();
        final empty = <String, AuthenticationSession>{};
        _cachedSessions = empty;
        return empty;
      }
      rethrow;
    }

    if (source == null || source.isEmpty) {
      final empty = <String, AuthenticationSession>{};
      _cachedSessions = empty;
      return empty;
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on Object {
      await _deleteSecretsBestEffort();
      final empty = <String, AuthenticationSession>{};
      _cachedSessions = empty;
      return empty;
    }

    if (decoded is! Map<String, Object?> ||
        decoded['version'] != _sessionsStorageVersion ||
        decoded['sessions'] is! Map<String, Object?>) {
      await _deleteSecretsBestEffort();
      final empty = <String, AuthenticationSession>{};
      _cachedSessions = empty;
      return empty;
    }

    final rawSessions = decoded['sessions']! as Map<String, Object?>;
    final sessions = <String, AuthenticationSession>{};
    for (final entry in rawSessions.entries) {
      final value = entry.value;
      if (entry.key.isEmpty || value is! Map<String, Object?>) continue;
      final token = value['token'];
      final tokenSecret = value['tokenSecret'];
      if (token is! String || tokenSecret is! String) continue;
      final session = AuthenticationSession(
        accountId: entry.key,
        token: token,
        tokenSecret: tokenSecret,
      );
      if (session.isValid) {
        sessions[entry.key] = session;
      }
    }

    _cachedSessions = sessions;
    return sessions;
  }

  Future<void> _writeSessions(
    Map<String, AuthenticationSession> sessions,
  ) async {
    try {
      if (sessions.isEmpty) {
        await _deleteSecrets();
      } else {
        final payload = <String, Object?>{
          'version': _sessionsStorageVersion,
          'sessions': <String, Object?>{
            for (final entry in sessions.entries)
              entry.key: <String, Object?>{
                'token': entry.value.token,
                'tokenSecret': entry.value.tokenSecret,
              },
          },
        };
        await _secureStorage.write(
          key: _sessionsKey,
          value: jsonEncode(payload),
        );
      }
      _cachedSessions = Map<String, AuthenticationSession>.of(sessions);
    } on Object {
      _cachedSessions = null;
      rethrow;
    }
  }

  Future<void> _writeMetadataState(_StoredMetadataState state) async {
    if (state.accounts.isEmpty) {
      await _preferences.remove(_stateKey);
      return;
    }
    await _preferences.setString(_stateKey, jsonEncode(state.toJson()));
  }

  Future<void> _deleteSecrets() async {
    await _secureStorage.delete(key: _sessionsKey);
  }

  Future<void> _deleteSecretsBestEffort() async {
    try {
      await _secureStorage.delete(key: _sessionsKey);
    } on Object {
      // Best-effort cleanup for fresh installs and corrupted keystore state.
    }
  }

  static bool _isCorruptedSecretError(PlatformException error) {
    final text = '${error.code} ${error.message ?? ''} ${error.details ?? ''}'
        .toLowerCase();
    return text.contains('badpadding') ||
        text.contains('aeadbadtag') ||
        text.contains('keystore') ||
        text.contains('invalidkey') ||
        text.contains('decrypt') ||
        text.contains('cipher');
  }

  static bool _isValidAccount(AuthenticatedAccount account) {
    return account.id.isNotEmpty &&
        account.name.isNotEmpty &&
        account.screenName.isNotEmpty;
  }

  static void _validateAccountId(String accountId) {
    if (accountId.isEmpty) {
      throw ArgumentError('The account identifier must not be empty.');
    }
  }
}

final class _StoredMetadataState {
  const new({this.activeAccountId, this.accounts = const []});

  final String? activeAccountId;
  final List<AuthenticatedAccount> accounts;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'version': SecureAuthenticationSessionStorage._storageVersion,
      'activeAccountId': activeAccountId,
      'accounts': accounts.map((account) => account.toJson()).toList(),
    };
  }
}
