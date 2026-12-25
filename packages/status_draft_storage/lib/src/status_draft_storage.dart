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
    return Directory('${root.path}/status_drafts/$key');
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

  /// Restores text and recreates the upload file from durable image bytes.
  Future<StoredStatusDraft?> read(String accountId) async {
    final folder = await _accountDirectory(accountId);
    final file = File('${folder.path}/draft.json');
    if (!file.existsSync()) return null;
    final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final content = json['content'] as String;
    final encodedPhoto = json['photo'] as String?;
    if (encodedPhoto == null) return StoredStatusDraft(content: content);
    final extension = json['extension'] as String;
    if (!_supportedExtensions.contains(extension)) {
      throw const FormatException('Unsupported draft photo format');
    }
    final bytes = base64Decode(encodedPhoto);
    final tempPhoto = File('${folder.path}/attachment_${_uniqueToken()}.tmp');
    final photo = File('${folder.path}/attachment.$extension');
    await tempPhoto.writeAsBytes(bytes, flush: true);
    await tempPhoto.rename(photo.path);
    return StoredStatusDraft(
      content: content,
      photoPath: photo.path,
      photoBytes: bytes,
    );
  }

  /// Atomically replaces the draft, including a copy of any temporary photo.
  Future<void> write(String accountId, StoredStatusDraft draft) async {
    final folder = await _accountDirectory(accountId);
    final extension = draft.photoBytes == null
        ? null
        : _validatedExtension(draft.photoPath);
    await folder.create(recursive: true);
    final temporary = File('${folder.path}/draft_${_uniqueToken()}.tmp');
    try {
      await temporary.writeAsString(
        jsonEncode({
          'content': draft.content,
          if (draft.photoBytes != null) ...{
            'photo': base64Encode(draft.photoBytes!),
            'extension': extension,
          },
        }),
        flush: true,
      );
      await temporary.rename('${folder.path}/draft.json');
    } on Object {
      if (temporary.existsSync()) {
        try {
          await temporary.delete();
        } on FileSystemException {
          // Best-effort cleanup of failed temp write.
        }
      }
      rethrow;
    }
    await _cleanupStaleAttachments(folder, keepExtension: extension);
  }

  Future<void> _cleanupStaleAttachments(
    Directory folder, {
    required String? keepExtension,
  }) async {
    try {
      await for (final entity in folder.list()) {
        if (entity is! File) continue;
        final name = entity.path.split(RegExp(r'[/\\]')).last;
        if (!name.startsWith('attachment.')) continue;
        if (keepExtension != null && name == 'attachment.$keepExtension') {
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
