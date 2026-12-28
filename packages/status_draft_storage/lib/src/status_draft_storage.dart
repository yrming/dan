import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// A draft read from local storage.
class StoredStatusDraft {
  /// Creates a stored draft.
  const StoredStatusDraft({
    required this.content,
    this.photoPath,
    this.photoBytes,
  });

  /// Unmodified composer text.
  final String content;

  /// Durable local attachment path.
  final String? photoPath;

  /// Attachment preview and upload bytes.
  final Uint8List? photoBytes;
}

/// Persists drafts in an application-owned directory, isolated by account.
class StatusDraftStorage {
  /// Injects the platform-specific application directory lookup.
  const StatusDraftStorage({required this.directory});

  /// Subdirectory under the application directory storing per-account drafts.
  ///
  /// Keep in sync with `AppDelegate.statusDraftsDirectoryName` in
  /// `ios/Runner/AppDelegate.swift` so iCloud backup exclusion stays active.
  static const draftsDirectoryName = 'status_drafts';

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

  /// Restores text and the durable attachment file for [accountId].
  ///
  /// Supports both binary attachment drafts (v2) and legacy Base64 JSON drafts
  /// (v1). Throws [FormatException] when stored JSON metadata is malformed.
  Future<StoredStatusDraft?> read(String accountId) async {
    final folder = await _accountDirectory(accountId);
    final file = File('${folder.path}/draft.json');
    if (!file.existsSync()) return null;

    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Malformed draft payload.');
    }
    final content = decoded['content'];
    if (content is! String) {
      throw const FormatException('Malformed draft content.');
    }

    final rawExtension = decoded['extension'];
    final encodedPhoto = decoded['photo'];
    if (encodedPhoto == null && rawExtension == null) {
      return StoredStatusDraft(content: content);
    }
    if (rawExtension is! String ||
        !_supportedExtensions.contains(rawExtension)) {
      throw const FormatException('Unsupported draft photo format');
    }

    final attachmentFileName = decoded['attachmentFile'];
    final resolvedFileName = switch (attachmentFileName) {
      final String name
          when name.isNotEmpty && !name.contains('/') && !name.contains(r'\') =>
        name,
      null => 'attachment.$rawExtension',
      _ => throw const FormatException('Malformed draft attachment file.'),
    };

    final photo = File('${folder.path}/$resolvedFileName');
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

      final temporary = File('${folder.path}/draft_${_uniqueToken()}.tmp');
      try {
        await temporary.writeAsString(
          jsonEncode({
            'version': 2,
            'content': content,
            'extension': rawExtension,
            'attachmentFile': migratedFileName,
          }),
          flush: true,
        );
        await temporary.rename(file.path);
        await _cleanupStaleAttachments(folder, keepFileName: migratedFileName);
      } on Object {
        await _deleteBestEffort(temporary);
        // Best-effort v1 -> v2 upgrade; still return the restored draft.
      }
      return StoredStatusDraft(
        content: content,
        photoPath: migratedPhoto.path,
        photoBytes: bytes,
      );
    }

    if (!photo.existsSync()) {
      // Preserve the intact draft text if the attachment file was removed.
      return StoredStatusDraft(content: content);
    }
    final bytes = await photo.readAsBytes();
    return StoredStatusDraft(
      content: content,
      photoPath: photo.path,
      photoBytes: bytes,
    );
  }

  /// Atomically replaces the draft, storing any attachment under a unique
  /// binary filename before committing `draft.json` and pruning stale files.
  Future<void> write(String accountId, StoredStatusDraft draft) async {
    final folder = await _accountDirectory(accountId);
    final photoBytes = draft.photoBytes;
    final extension = photoBytes == null
        ? null
        : _validatedExtension(draft.photoPath);
    await folder.create(recursive: true);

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

    final temporary = File('${folder.path}/draft_${_uniqueToken()}.tmp');
    try {
      await temporary.writeAsString(
        jsonEncode({
          'version': 2,
          'content': draft.content,
          'extension': ?extension,
          'attachmentFile': ?attachmentFileName,
        }),
        flush: true,
      );
      await temporary.rename('${folder.path}/draft.json');
    } on Object {
      await _deleteBestEffort(temporary);
      if (attachmentFileName != null) {
        await _deleteBestEffort(File('${folder.path}/$attachmentFileName'));
      }
      rethrow;
    }
    await _cleanupStaleAttachments(folder, keepFileName: attachmentFileName);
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
    required String? keepFileName,
  }) async {
    try {
      await for (final entity in folder.list()) {
        if (entity is! File) continue;
        final name = entity.path.split(RegExp(r'[/\\]')).last;
        if (!name.startsWith('attachment.') &&
            !name.startsWith('attachment_')) {
          continue;
        }
        if (keepFileName != null && name == keepFileName) {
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

  /// Deletes only this account's saved draft and restored attachment.
  Future<void> delete(String accountId) async {
    final folder = await _accountDirectory(accountId);
    if (folder.existsSync()) await folder.delete(recursive: true);
  }
}
