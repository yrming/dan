import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// A draft read from or written to local storage.
class StoredStatusDraft {
  /// Creates a stored draft.
  ///
  /// Leave [id] empty when creating a brand-new draft so [StatusDraftStorage]
  /// assigns a unique identifier.
  const new({
    required this.content,
    required this.updatedAt,
    this.id = '',
    this.photoPath,
    this.photoBytes,
  });

  /// Unique identifier of this draft within an account.
  final String id;

  /// Unmodified composer text.
  final String content;

  /// Timestamp when this draft was last saved (UTC).
  final DateTime updatedAt;

  /// Durable local attachment path, if this draft has an attachment.
  final String? photoPath;

  /// Attachment preview and upload bytes, populated by
  /// [StatusDraftStorage.read] and required when writing an attachment.
  final Uint8List? photoBytes;
}

class _DraftEntry {
  const new({
    required this.id,
    required this.content,
    required this.updatedAt,
    this.extension,
    this.attachmentFile,
  });

  final String id;
  final String content;
  final DateTime updatedAt;
  final String? extension;
  final String? attachmentFile;

  Map<String, Object?> toJson() => {
    'id': id,
    'content': content,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'extension': ?extension,
    'attachmentFile': ?attachmentFile,
  };
}

/// Persists multiple drafts per account in an application-owned directory.
class StatusDraftStorage {
  /// Injects the platform-specific application directory lookup.
  new({required this.directory});

  /// Subdirectory under the application directory storing per-account drafts.
  ///
  /// Keep in sync with `AppDelegate.statusDraftsDirectoryName` in
  /// `ios/Runner/AppDelegate.swift` so iCloud backup exclusion stays active.
  static const draftsDirectoryName = 'status_drafts';

  static const _currentVersion = 3;
  static const _indexFileName = 'drafts.json';
  static const _legacyDraftFileName = 'draft.json';
  static const _legacyDraftId = 'legacy_draft';
  static const _supportedExtensions = ['jpg', 'jpeg', 'png', 'gif'];
  static final Random _random = Random();

  /// Application-owned root directory provider.
  final Future<Directory> Function() directory;

  final Map<String, Future<void>> _accountLocks = {};

  String _accountKey(String accountId) {
    if (accountId.trim().isEmpty) {
      throw ArgumentError.value(accountId, 'accountId', 'Must not be empty.');
    }
    return base64Url.encode(utf8.encode(accountId));
  }

  Future<Directory> _accountDirectory(String accountId) async {
    final key = _accountKey(accountId);
    final root = await directory();
    return Directory('${root.path}/$draftsDirectoryName/$key');
  }

  Future<T> _withAccountLock<T>(
    String accountId,
    Future<T> Function() action,
  ) async {
    final key = _accountKey(accountId);
    final previous = _accountLocks[key];
    final completer = Completer<void>();
    _accountLocks[key] = completer.future;
    try {
      if (previous != null) await previous;
      return await action();
    } finally {
      completer.complete();
      if (identical(_accountLocks[key], completer.future)) {
        unawaited(_accountLocks.remove(key));
      }
    }
  }

  void _validateDraftId(String draftId) {
    if (draftId.trim().isEmpty) {
      throw ArgumentError.value(draftId, 'draftId', 'Must not be empty.');
    }
  }

  String _validatedExtension(String? photoPath) {
    if (photoPath == null || photoPath.trim().isEmpty) {
      throw const FormatException('Missing draft photo path.');
    }
    final fileName = photoPath.split(RegExp(r'[/\\]')).last;
    final dotIndex = fileName.lastIndexOf('.');
    if (dotIndex <= 0 || dotIndex == fileName.length - 1) {
      throw const FormatException('Unsupported draft photo format');
    }
    final extension = fileName.substring(dotIndex + 1).toLowerCase();
    if (!_supportedExtensions.contains(extension)) {
      throw const FormatException('Unsupported draft photo format');
    }
    return extension;
  }

  String _uniqueToken() =>
      '${DateTime.now().microsecondsSinceEpoch}_${_random.nextInt(1 << 32)}';

  String? _tryValidatedAttachmentFileName(Object? value) {
    if (value is! String ||
        value.isEmpty ||
        value.contains('/') ||
        value.contains(r'\')) {
      return null;
    }
    return value;
  }

  /// Lists all saved drafts for [accountId], ordered by
  /// [StoredStatusDraft.updatedAt] descending, without reading attachment bytes
  /// into memory.
  ///
  /// Automatically migrates legacy single-draft `draft.json` files (v1/v2) into
  /// the v3 multi-draft index on first read.
  Future<List<StoredStatusDraft>> list(String accountId) {
    return _withAccountLock(accountId, () async {
      final folder = await _accountDirectory(accountId);
      final entries = await _readEntries(folder);
      entries.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return entries.map((entry) {
        final attachmentFile = entry.attachmentFile;
        String? photoPath;
        if (attachmentFile != null) {
          final file = File('${folder.path}/$attachmentFile');
          if (file.existsSync()) photoPath = file.path;
        }
        return StoredStatusDraft(
          id: entry.id,
          content: entry.content,
          updatedAt: entry.updatedAt,
          photoPath: photoPath,
        );
      }).toList();
    });
  }

  /// Restores text and the durable attachment bytes for [draftId] under
  /// [accountId], or returns `null` when no matching draft exists.
  Future<StoredStatusDraft?> read(String accountId, String draftId) async {
    _validateDraftId(draftId);
    return await _withAccountLock(accountId, () async {
      final folder = await _accountDirectory(accountId);
      final entries = await _readEntries(folder);
      final entry = _findEntry(entries, draftId);
      if (entry == null) return null;

      final attachmentFile = entry.attachmentFile;
      if (attachmentFile == null) {
        return StoredStatusDraft(
          id: entry.id,
          content: entry.content,
          updatedAt: entry.updatedAt,
        );
      }

      final photo = File('${folder.path}/$attachmentFile');
      if (!photo.existsSync()) {
        // Preserve the intact draft text if the attachment file was removed.
        return StoredStatusDraft(
          id: entry.id,
          content: entry.content,
          updatedAt: entry.updatedAt,
        );
      }
      final bytes = await photo.readAsBytes();
      return StoredStatusDraft(
        id: entry.id,
        content: entry.content,
        updatedAt: entry.updatedAt,
        photoPath: photo.path,
        photoBytes: bytes,
      );
    });
  }

  /// Atomically creates or updates a draft for [accountId] and returns the
  /// persisted draft with its resolved identifier and durable attachment path.
  Future<StoredStatusDraft> write(
    String accountId,
    StoredStatusDraft draft,
  ) async {
    final photoBytes = draft.photoBytes;
    final extension = photoBytes == null
        ? null
        : _validatedExtension(draft.photoPath);
    return await _withAccountLock(accountId, () async {
      final folder = await _accountDirectory(accountId);
      await folder.create(recursive: true);

      final entries = await _readEntries(folder);
      final resolvedId = draft.id.trim().isEmpty
          ? _uniqueToken()
          : draft.id.trim();
      final updatedAt = draft.updatedAt.toUtc();

      String? attachmentFileName;
      if (photoBytes != null && extension != null) {
        final token = _uniqueToken();
        final tempPhoto = File('${folder.path}/attachment_$token.tmp');
        attachmentFileName = 'attachment_$token.$extension';
        final photoFile = File('${folder.path}/$attachmentFileName');
        try {
          await tempPhoto.writeAsBytes(photoBytes, flush: true);
          await tempPhoto.rename(photoFile.path);
        } on Object {
          await _deleteBestEffort(tempPhoto);
          rethrow;
        }
      }

      final updatedEntry = _DraftEntry(
        id: resolvedId,
        content: draft.content,
        updatedAt: updatedAt,
        extension: extension,
        attachmentFile: attachmentFileName,
      );
      final nextEntries = [
        updatedEntry,
        ...entries.where((entry) => entry.id != resolvedId),
      ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

      try {
        await _writeIndex(folder, nextEntries);
      } on Object {
        if (attachmentFileName != null) {
          await _deleteBestEffort(File('${folder.path}/$attachmentFileName'));
        }
        rethrow;
      }

      await _cleanupStaleFiles(
        folder,
        keepFileNames: _referencedAttachmentNames(nextEntries),
      );

      return StoredStatusDraft(
        id: resolvedId,
        content: draft.content,
        updatedAt: updatedAt,
        photoPath: attachmentFileName == null
            ? null
            : '${folder.path}/$attachmentFileName',
        photoBytes: photoBytes,
      );
    });
  }

  /// Deletes a single draft [draftId] and its attachment for [accountId].
  Future<void> delete(String accountId, String draftId) async {
    _validateDraftId(draftId);
    return await _withAccountLock(accountId, () async {
      final folder = await _accountDirectory(accountId);
      if (!folder.existsSync()) return;

      final entries = await _readEntries(folder);
      final remaining = entries.where((entry) => entry.id != draftId).toList();
      if (remaining.length == entries.length) return;

      if (remaining.isEmpty) {
        await folder.delete(recursive: true);
        return;
      }

      await _writeIndex(folder, remaining);
      await _cleanupStaleFiles(
        folder,
        keepFileNames: _referencedAttachmentNames(remaining),
      );
    });
  }

  /// Deletes every saved draft and attachment for [accountId].
  Future<void> deleteAll(String accountId) {
    return _withAccountLock(accountId, () async {
      final folder = await _accountDirectory(accountId);
      if (folder.existsSync()) await folder.delete(recursive: true);
    });
  }

  Future<List<_DraftEntry>> _readEntries(Directory folder) async {
    final indexFile = File('${folder.path}/$_indexFileName');
    if (indexFile.existsSync()) {
      return await _parseIndexFile(folder, indexFile);
    }

    final legacyFile = File('${folder.path}/$_legacyDraftFileName');
    if (!legacyFile.existsSync()) return [];

    final migrated = await _migrateLegacyDraft(folder, legacyFile);
    return migrated == null ? [] : [migrated];
  }

  Future<List<_DraftEntry>> _parseIndexFile(
    Directory folder,
    File indexFile,
  ) async {
    final Object? decoded;
    try {
      decoded = jsonDecode(await indexFile.readAsString());
    } on FormatException {
      await _quarantineCorruptFile(folder, indexFile, prefix: 'drafts');
      return [];
    }

    if (decoded is! Map<String, dynamic>) {
      await _quarantineCorruptFile(folder, indexFile, prefix: 'drafts');
      return [];
    }

    final version = decoded['version'];
    if (version is int && version > _currentVersion) {
      throw FormatException('Unsupported drafts index version: $version.');
    }
    if (version != null && version is! int) {
      await _quarantineCorruptFile(folder, indexFile, prefix: 'drafts');
      return [];
    }

    final rawDrafts = decoded['drafts'];
    if (rawDrafts is! List) {
      await _quarantineCorruptFile(folder, indexFile, prefix: 'drafts');
      return [];
    }

    final entries = <_DraftEntry>[];
    for (final raw in rawDrafts) {
      final entry = _tryParseEntry(raw);
      if (entry != null) entries.add(entry);
    }
    return entries;
  }

  _DraftEntry? _tryParseEntry(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final id = raw['id'];
    final content = raw['content'];
    final rawUpdatedAt = raw['updatedAt'];
    if (id is! String || id.trim().isEmpty) return null;
    if (content is! String) return null;
    if (rawUpdatedAt is! String) return null;
    final updatedAt = DateTime.tryParse(rawUpdatedAt)?.toUtc();
    if (updatedAt == null) return null;

    final rawExtension = raw['extension'];
    final rawAttachmentFile = raw['attachmentFile'];
    if (rawExtension == null && rawAttachmentFile == null) {
      return _DraftEntry(id: id, content: content, updatedAt: updatedAt);
    }
    if (rawExtension is! String ||
        !_supportedExtensions.contains(rawExtension)) {
      return null;
    }
    final attachmentFile = _tryValidatedAttachmentFileName(rawAttachmentFile);
    if (attachmentFile == null) return null;

    return _DraftEntry(
      id: id,
      content: content,
      updatedAt: updatedAt,
      extension: rawExtension,
      attachmentFile: attachmentFile,
    );
  }

  Future<_DraftEntry?> _migrateLegacyDraft(
    Directory folder,
    File legacyFile,
  ) async {
    final Object? decoded;
    try {
      decoded = jsonDecode(await legacyFile.readAsString());
    } on FormatException {
      await _quarantineCorruptFile(folder, legacyFile, prefix: 'draft');
      return null;
    }
    if (decoded is! Map<String, dynamic>) {
      await _quarantineCorruptFile(folder, legacyFile, prefix: 'draft');
      return null;
    }
    final content = decoded['content'];
    if (content is! String) {
      await _quarantineCorruptFile(folder, legacyFile, prefix: 'draft');
      return null;
    }

    final updatedAt = legacyFile.lastModifiedSync().toUtc();
    final rawExtension = decoded['extension'];
    final encodedPhoto = decoded['photo'];

    String? extension;
    String? attachmentFile;
    if (encodedPhoto != null || rawExtension != null) {
      if (rawExtension is String &&
          _supportedExtensions.contains(rawExtension)) {
        final rawAttachmentFile = decoded['attachmentFile'];
        final resolvedFileName = rawAttachmentFile == null
            ? 'attachment.$rawExtension'
            : _tryValidatedAttachmentFileName(rawAttachmentFile);
        if (resolvedFileName != null) {
          if (encodedPhoto is String) {
            try {
              final bytes = base64Decode(encodedPhoto);
              final token = _uniqueToken();
              final migratedFileName = 'attachment_$token.$rawExtension';
              final migratedPhoto = File('${folder.path}/$migratedFileName');
              final tempPhoto = File('${folder.path}/attachment_$token.tmp');
              try {
                await tempPhoto.writeAsBytes(bytes, flush: true);
                await tempPhoto.rename(migratedPhoto.path);
              } on Object {
                await _deleteBestEffort(tempPhoto);
                rethrow;
              }
              extension = rawExtension;
              attachmentFile = migratedFileName;
            } on Object {
              // Best-effort photo migration; keep the legacy draft text.
            }
          } else if (encodedPhoto == null) {
            final photo = File('${folder.path}/$resolvedFileName');
            if (photo.existsSync()) {
              extension = rawExtension;
              attachmentFile = resolvedFileName;
            }
          }
        }
      }
    }

    final entry = _DraftEntry(
      id: _legacyDraftId,
      content: content,
      updatedAt: updatedAt,
      extension: extension,
      attachmentFile: attachmentFile,
    );

    try {
      await _writeIndex(folder, [entry]);
      await _deleteBestEffort(legacyFile);
      await _cleanupStaleFiles(
        folder,
        keepFileNames: _referencedAttachmentNames([entry]),
      );
    } on Object {
      // Best-effort v1/v2 -> v3 upgrade; fixed id keeps read/delete consistent.
    }

    return entry;
  }

  Future<void> _quarantineCorruptFile(
    Directory folder,
    File file, {
    required String prefix,
  }) async {
    if (!file.existsSync()) return;
    final backup = File(
      '${folder.path}/$prefix.corrupt.${_uniqueToken()}.json',
    );
    try {
      await file.rename(backup.path);
    } on FileSystemException {
      await _deleteBestEffort(file);
    }
  }

  Future<void> _writeIndex(Directory folder, List<_DraftEntry> entries) async {
    final temporary = File('${folder.path}/drafts_${_uniqueToken()}.tmp');
    try {
      await temporary.writeAsString(
        jsonEncode({
          'version': _currentVersion,
          'drafts': entries.map((entry) => entry.toJson()).toList(),
        }),
        flush: true,
      );
      await temporary.rename('${folder.path}/$_indexFileName');
    } on Object {
      await _deleteBestEffort(temporary);
      rethrow;
    }
  }

  _DraftEntry? _findEntry(List<_DraftEntry> entries, String draftId) {
    for (final entry in entries) {
      if (entry.id == draftId) return entry;
    }
    return null;
  }

  Set<String> _referencedAttachmentNames(List<_DraftEntry> entries) {
    return {
      for (final entry in entries)
        if (entry.attachmentFile != null) entry.attachmentFile!,
    };
  }

  Future<void> _deleteBestEffort(File file) async {
    if (!file.existsSync()) return;
    try {
      await file.delete();
    } on FileSystemException {
      // Best-effort cleanup of failed temp write.
    }
  }

  Future<void> _cleanupStaleFiles(
    Directory folder, {
    required Set<String> keepFileNames,
  }) async {
    try {
      await for (final entity in folder.list()) {
        if (entity is! File) continue;
        final name = entity.path.split(RegExp(r'[/\\]')).last;
        final isStaleTemp =
            name.endsWith('.tmp') &&
            (name.startsWith('drafts_') || name.startsWith('attachment_'));
        final isAttachment =
            name.startsWith('attachment.') || name.startsWith('attachment_');
        if (!isStaleTemp && !isAttachment) {
          continue;
        }
        if (!isStaleTemp && keepFileNames.contains(name)) {
          continue;
        }
        try {
          await entity.delete();
        } on FileSystemException {
          // Best-effort cleanup of stale attachment or temporary files.
        }
      }
    } on FileSystemException {
      // Best-effort cleanup.
    }
  }
}
