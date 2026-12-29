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
  const new({required this.directory});

  /// Subdirectory under the application directory storing per-account drafts.
  ///
  /// Keep in sync with `AppDelegate.statusDraftsDirectoryName` in
  /// `ios/Runner/AppDelegate.swift` so iCloud backup exclusion stays active.
  static const draftsDirectoryName = 'status_drafts';

  static const _indexFileName = 'drafts.json';
  static const _legacyDraftFileName = 'draft.json';
  static const _supportedExtensions = ['jpg', 'jpeg', 'png', 'gif'];
  static final Random _random = Random();

  /// Application-owned root directory provider.
  final Future<Directory> Function() directory;

  Future<Directory> _accountDirectory(String accountId) async {
    if (accountId.trim().isEmpty) {
      throw ArgumentError.value(accountId, 'accountId', 'Must not be empty.');
    }
    final root = await directory();
    final key = base64Url.encode(utf8.encode(accountId));
    return Directory('${root.path}/$draftsDirectoryName/$key');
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

  String _validatedAttachmentFileName(Object? value) {
    if (value is! String ||
        value.isEmpty ||
        value.contains('/') ||
        value.contains(r'\')) {
      throw const FormatException('Malformed draft attachment file.');
    }
    return value;
  }

  /// Lists all saved drafts for [accountId], ordered by
  /// [StoredStatusDraft.updatedAt] descending, without reading attachment bytes
  /// into memory.
  ///
  /// Automatically migrates legacy single-draft `draft.json` files (v1/v2) into
  /// the v3 multi-draft index on first read.
  Future<List<StoredStatusDraft>> list(String accountId) async {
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
  }

  /// Restores text and the durable attachment bytes for [draftId] under
  /// [accountId], or returns `null` when no matching draft exists.
  Future<StoredStatusDraft?> read(String accountId, String draftId) async {
    _validateDraftId(draftId);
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
  }

  /// Atomically creates or updates a draft for [accountId] and returns the
  /// persisted draft with its resolved identifier and durable attachment path.
  Future<StoredStatusDraft> write(
    String accountId,
    StoredStatusDraft draft,
  ) async {
    final folder = await _accountDirectory(accountId);
    final photoBytes = draft.photoBytes;
    final extension = photoBytes == null
        ? null
        : _validatedExtension(draft.photoPath);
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

    await _cleanupStaleAttachments(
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
  }

  /// Deletes a single draft [draftId] and its attachment for [accountId].
  Future<void> delete(String accountId, String draftId) async {
    _validateDraftId(draftId);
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
    await _cleanupStaleAttachments(
      folder,
      keepFileNames: _referencedAttachmentNames(remaining),
    );
  }

  /// Deletes every saved draft and attachment for [accountId].
  Future<void> deleteAll(String accountId) async {
    final folder = await _accountDirectory(accountId);
    if (folder.existsSync()) await folder.delete(recursive: true);
  }

  Future<List<_DraftEntry>> _readEntries(Directory folder) async {
    final indexFile = File('${folder.path}/$_indexFileName');
    if (indexFile.existsSync()) {
      return await _parseIndexFile(indexFile);
    }

    final legacyFile = File('${folder.path}/$_legacyDraftFileName');
    if (!legacyFile.existsSync()) return [];

    final migrated = await _migrateLegacyDraft(folder, legacyFile);
    return [migrated];
  }

  Future<List<_DraftEntry>> _parseIndexFile(File indexFile) async {
    final decoded = jsonDecode(await indexFile.readAsString());
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Malformed drafts payload.');
    }
    final rawDrafts = decoded['drafts'];
    if (rawDrafts is! List) {
      throw const FormatException('Malformed drafts list.');
    }

    final entries = <_DraftEntry>[];
    for (final raw in rawDrafts) {
      if (raw is! Map<String, dynamic>) {
        throw const FormatException('Malformed draft entry.');
      }
      final id = raw['id'];
      final content = raw['content'];
      final rawUpdatedAt = raw['updatedAt'];
      if (id is! String || id.trim().isEmpty) {
        throw const FormatException('Malformed draft id.');
      }
      if (content is! String) {
        throw const FormatException('Malformed draft content.');
      }
      if (rawUpdatedAt is! String) {
        throw const FormatException('Malformed draft timestamp.');
      }
      final updatedAt = DateTime.tryParse(rawUpdatedAt)?.toUtc();
      if (updatedAt == null) {
        throw const FormatException('Malformed draft timestamp.');
      }

      final rawExtension = raw['extension'];
      final rawAttachmentFile = raw['attachmentFile'];
      if (rawExtension == null && rawAttachmentFile == null) {
        entries.add(
          _DraftEntry(id: id, content: content, updatedAt: updatedAt),
        );
        continue;
      }
      if (rawExtension is! String ||
          !_supportedExtensions.contains(rawExtension)) {
        throw const FormatException('Unsupported draft photo format');
      }
      final attachmentFile = _validatedAttachmentFileName(rawAttachmentFile);
      entries.add(
        _DraftEntry(
          id: id,
          content: content,
          updatedAt: updatedAt,
          extension: rawExtension,
          attachmentFile: attachmentFile,
        ),
      );
    }
    return entries;
  }

  Future<_DraftEntry> _migrateLegacyDraft(
    Directory folder,
    File legacyFile,
  ) async {
    final decoded = jsonDecode(await legacyFile.readAsString());
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Malformed draft payload.');
    }
    final content = decoded['content'];
    if (content is! String) {
      throw const FormatException('Malformed draft content.');
    }

    final updatedAt = legacyFile.lastModifiedSync().toUtc();
    final id = _uniqueToken();
    final rawExtension = decoded['extension'];
    final encodedPhoto = decoded['photo'];

    String? extension;
    String? attachmentFile;
    if (encodedPhoto != null || rawExtension != null) {
      if (rawExtension is! String ||
          !_supportedExtensions.contains(rawExtension)) {
        throw const FormatException('Unsupported draft photo format');
      }
      extension = rawExtension;
      final rawAttachmentFile = decoded['attachmentFile'];
      final resolvedFileName = switch (rawAttachmentFile) {
        null => 'attachment.$rawExtension',
        _ => _validatedAttachmentFileName(rawAttachmentFile),
      };

      if (encodedPhoto != null) {
        if (encodedPhoto is! String) {
          throw const FormatException('Malformed draft photo payload.');
        }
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
        attachmentFile = migratedFileName;
      } else {
        final photo = File('${folder.path}/$resolvedFileName');
        if (photo.existsSync()) {
          attachmentFile = resolvedFileName;
        } else {
          extension = null;
        }
      }
    }

    final entry = _DraftEntry(
      id: id,
      content: content,
      updatedAt: updatedAt,
      extension: extension,
      attachmentFile: attachmentFile,
    );

    try {
      await _writeIndex(folder, [entry]);
      await _deleteBestEffort(legacyFile);
      await _cleanupStaleAttachments(
        folder,
        keepFileNames: _referencedAttachmentNames([entry]),
      );
    } on Object {
      // Best-effort v1/v2 -> v3 upgrade; still return the restored draft.
    }

    return entry;
  }

  Future<void> _writeIndex(Directory folder, List<_DraftEntry> entries) async {
    final temporary = File('${folder.path}/drafts_${_uniqueToken()}.tmp');
    try {
      await temporary.writeAsString(
        jsonEncode({
          'version': 3,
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

  Future<void> _cleanupStaleAttachments(
    Directory folder, {
    required Set<String> keepFileNames,
  }) async {
    try {
      await for (final entity in folder.list()) {
        if (entity is! File) continue;
        final name = entity.path.split(RegExp(r'[/\\]')).last;
        if (!name.startsWith('attachment.') &&
            !name.startsWith('attachment_')) {
          continue;
        }
        if (keepFileNames.contains(name)) {
          continue;
        }
        try {
          await entity.delete();
        } on FileSystemException {
          // Best-effort cleanup of stale attachment copies.
        }
      }
    } on FileSystemException {
      // Best-effort cleanup.
    }
  }
}
