import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:status_draft_storage/status_draft_storage.dart';
import 'package:test/test.dart';

void main() {
  group(StatusDraftStorage, () {
    late Directory directory;
    late StatusDraftStorage storage;
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('dan_draft_test_');
      storage = StatusDraftStorage(directory: () async => directory);
    });
    tearDown(() async {
      await directory.delete(recursive: true);
    });
    group('read and write', () {
      test('returns null when no draft was saved', () async {
        expect(await storage.read('author'), isNull);
      });
      test(
        'restores exact text and photo after storage is recreated',
        () async {
          final bytes = Uint8List.fromList([1, 2, 3]);
          await storage.write(
            'author',
            StoredStatusDraft(
              content: '  草稿\n第二行 ',
              photoPath: '/temporary/photo.PNG',
              photoBytes: bytes,
            ),
          );
          final reopened = StatusDraftStorage(directory: () async => directory);
          final draft = (await reopened.read('author'))!;
          expect(draft.content, '  草稿\n第二行 ');
          expect(draft.photoBytes, bytes);
          expect(await File(draft.photoPath!).readAsBytes(), bytes);
          expect(draft.photoPath, startsWith(directory.path));
        },
      );
      test(
        'replaces content and removes the old attachment from the draft',
        () async {
          await storage.write(
            'author',
            StoredStatusDraft(
              content: '旧',
              photoPath: '/a.jpg',
              photoBytes: Uint8List.fromList([1]),
            ),
          );
          await storage.write('author', const StoredStatusDraft(content: '新'));
          final draft = (await storage.read('author'))!;
          expect(draft.content, '新');
          expect(draft.photoPath, isNull);
          expect(draft.photoBytes, isNull);
        },
      );
    });
    group('delete', () {
      test('isolates accounts and clears only the requested account', () async {
        await storage.write('../first', const StoredStatusDraft(content: '甲'));
        await storage.write('second', const StoredStatusDraft(content: '乙'));
        await storage.delete('../first');
        await storage.delete('../first');
        expect(await storage.read('../first'), isNull);
        expect((await storage.read('second'))!.content, '乙');
      });

      test('rejects empty accountId without deleting other accounts', () async {
        await storage.write('keep', const StoredStatusDraft(content: '保留'));
        await expectLater(storage.delete(''), throwsArgumentError);
        await expectLater(storage.read('   '), throwsArgumentError);
        await expectLater(
          storage.write('', const StoredStatusDraft(content: 'bad')),
          throwsArgumentError,
        );
        expect((await storage.read('keep'))!.content, '保留');
      });

      test('rejects unsupported draft photo extensions on write', () async {
        await expectLater(
          storage.write(
            'author',
            StoredStatusDraft(
              content: 'heic',
              photoPath: '/tmp/photo.heic',
              photoBytes: Uint8List.fromList([1, 2, 3]),
            ),
          ),
          throwsFormatException,
        );
      });

      test('throws FormatException on malformed draft JSON types', () async {
        final key = base64Url.encode(utf8.encode('author'));
        final folder = Directory('${directory.path}/status_drafts/$key');
        await folder.create(recursive: true);
        await File(
          '${folder.path}/draft.json',
        ).writeAsString(jsonEncode({'content': 123}));

        await expectLater(storage.read('author'), throwsFormatException);
      });

      test(
        'restores and upgrades legacy v1 base64 draft JSON payloads to v2',
        () async {
          final bytes = Uint8List.fromList([7, 8, 9]);
          final key = base64Url.encode(utf8.encode('legacy'));
          final folder = Directory('${directory.path}/status_drafts/$key');
          await folder.create(recursive: true);
          final draftFile = File('${folder.path}/draft.json');
          await draftFile.writeAsString(
            jsonEncode({
              'content': 'legacy draft',
              'photo': base64Encode(bytes),
              'extension': 'jpg',
            }),
          );

          final draft = (await storage.read('legacy'))!;
          expect(draft.content, 'legacy draft');
          expect(draft.photoBytes, bytes);
          expect(draft.photoPath, endsWith('.jpg'));
          expect(await File(draft.photoPath!).readAsBytes(), bytes);

          final upgraded =
              jsonDecode(await draftFile.readAsString())
                  as Map<String, dynamic>;
          expect(upgraded['version'], 2);
          expect(upgraded.containsKey('photo'), isFalse);
          expect(upgraded['attachmentFile'], isA<String>());

          // Subsequent reads reuse the migrated v2 binary attachment without
          // rewriting draft.json or creating new attachment files.
          final secondRead = (await storage.read('legacy'))!;
          expect(secondRead.content, 'legacy draft');
          expect(secondRead.photoPath, draft.photoPath);
          expect(secondRead.photoBytes, bytes);
        },
      );

      test(
        'preserves draft text when the stored attachment file is missing',
        () async {
          await storage.write(
            'author',
            StoredStatusDraft(
              content: '完好的正文',
              photoPath: '/tmp/photo.png',
              photoBytes: Uint8List.fromList([1, 2, 3]),
            ),
          );
          final key = base64Url.encode(utf8.encode('author'));
          final folder = Directory('${directory.path}/status_drafts/$key');
          for (final entity in folder.listSync()) {
            if (entity is File && !entity.path.endsWith('draft.json')) {
              await entity.delete();
            }
          }

          final draft = (await storage.read('author'))!;
          expect(draft.content, '完好的正文');
          expect(draft.photoPath, isNull);
          expect(draft.photoBytes, isNull);
        },
      );
    });
  });
}
