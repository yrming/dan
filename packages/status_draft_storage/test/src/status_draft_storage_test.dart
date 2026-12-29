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
      if (directory.existsSync()) {
        await directory.delete(recursive: true);
      }
    });

    Directory accountFolder(String accountId) {
      final key = base64Url.encode(utf8.encode(accountId));
      return Directory('${directory.path}/status_drafts/$key');
    }

    group('list, read, and write', () {
      test('returns empty list when no drafts were saved', () async {
        expect(await storage.list('author'), isEmpty);
        expect(await storage.read('author', 'missing'), isNull);
      });

      test('stores multiple drafts ordered by updatedAt descending and loads '
          'bytes on read', () async {
        final firstBytes = Uint8List.fromList([1, 2, 3]);
        final secondBytes = Uint8List.fromList([4, 5, 6]);
        final older = await storage.write(
          'author',
          StoredStatusDraft(
            content: '  草稿一\n第二行 ',
            updatedAt: DateTime.utc(2026, 12, 29, 10),
            photoPath: '/temporary/photo.PNG',
            photoBytes: firstBytes,
          ),
        );
        final newer = await storage.write(
          'author',
          StoredStatusDraft(
            content: '草稿二',
            updatedAt: DateTime.utc(2026, 12, 29, 11),
            photoPath: '/temporary/anim.GIF',
            photoBytes: secondBytes,
          ),
        );

        final reopened = StatusDraftStorage(directory: () async => directory);
        final listed = await reopened.list('author');
        expect(listed.map((draft) => draft.id), [newer.id, older.id]);
        expect(listed[0].content, '草稿二');
        expect(listed[0].photoPath, startsWith(directory.path));
        expect(listed[0].photoBytes, isNull);
        expect(listed[1].content, '  草稿一\n第二行 ');
        expect(listed[1].photoPath, startsWith(directory.path));
        expect(listed[1].photoBytes, isNull);

        final restoredOlder = (await reopened.read('author', older.id))!;
        expect(restoredOlder.content, '  草稿一\n第二行 ');
        expect(restoredOlder.photoBytes, firstBytes);
        expect(await File(restoredOlder.photoPath!).readAsBytes(), firstBytes);

        final restoredNewer = (await reopened.read('author', newer.id))!;
        expect(restoredNewer.content, '草稿二');
        expect(restoredNewer.photoBytes, secondBytes);
      });

      test('updates an existing draft in place and prunes its stale attachment '
          'without affecting other drafts', () async {
        final first = await storage.write(
          'author',
          StoredStatusDraft(
            content: '旧内容',
            updatedAt: DateTime.utc(2026, 12, 29, 10),
            photoPath: '/a.jpg',
            photoBytes: Uint8List.fromList([1]),
          ),
        );
        final second = await storage.write(
          'author',
          StoredStatusDraft(
            content: '另一条',
            updatedAt: DateTime.utc(2026, 12, 29, 11),
            photoPath: '/b.png',
            photoBytes: Uint8List.fromList([2]),
          ),
        );

        final updated = await storage.write(
          'author',
          StoredStatusDraft(
            id: first.id,
            content: '更新后的内容',
            updatedAt: DateTime.utc(2026, 12, 29, 12),
          ),
        );

        expect(updated.id, first.id);
        expect(File(first.photoPath!).existsSync(), isFalse);
        expect(File(second.photoPath!).existsSync(), isTrue);

        final listed = await storage.list('author');
        expect(listed.map((draft) => draft.id), [first.id, second.id]);
        expect(listed.first.content, '更新后的内容');
        expect(listed.first.photoPath, isNull);

        final restoredFirst = (await storage.read('author', first.id))!;
        expect(restoredFirst.content, '更新后的内容');
        expect(restoredFirst.photoPath, isNull);
        expect(restoredFirst.photoBytes, isNull);
      });

      test(
        'migrates legacy v1 base64 draft.json to v3 drafts.json cleanly',
        () async {
          final bytes = Uint8List.fromList([7, 8, 9]);
          final folder = accountFolder('legacy');
          await folder.create(recursive: true);
          final legacyFile = File('${folder.path}/draft.json');
          await legacyFile.writeAsString(
            jsonEncode({
              'content': 'legacy v1 draft',
              'photo': base64Encode(bytes),
              'extension': 'jpg',
            }),
          );

          final listed = await storage.list('legacy');
          expect(listed, hasLength(1));
          expect(listed.single.content, 'legacy v1 draft');
          expect(listed.single.photoPath, endsWith('.jpg'));
          expect(legacyFile.existsSync(), isFalse);
          expect(File('${folder.path}/drafts.json').existsSync(), isTrue);

          final restored = (await storage.read('legacy', listed.single.id))!;
          expect(restored.photoBytes, bytes);
          expect(await File(restored.photoPath!).readAsBytes(), bytes);
        },
      );

      test(
        'migrates legacy v2 binary draft.json to v3 drafts.json cleanly',
        () async {
          final bytes = Uint8List.fromList([3, 4, 5]);
          final folder = accountFolder('legacy-v2');
          await folder.create(recursive: true);
          await File('${folder.path}/attachment_old.png').writeAsBytes(bytes);
          await File('${folder.path}/draft.json').writeAsString(
            jsonEncode({
              'version': 2,
              'content': 'legacy v2 draft',
              'extension': 'png',
              'attachmentFile': 'attachment_old.png',
            }),
          );

          final listed = await storage.list('legacy-v2');
          expect(listed, hasLength(1));
          expect(listed.single.content, 'legacy v2 draft');
          final restored = (await storage.read('legacy-v2', listed.single.id))!;
          expect(restored.photoBytes, bytes);
          expect(File('${folder.path}/draft.json').existsSync(), isFalse);
          expect(File('${folder.path}/drafts.json').existsSync(), isTrue);
        },
      );

      test(
        'uses a deterministic id when legacy draft index persistence fails',
        () async {
          final folder = accountFolder('legacy-readonly');
          await folder.create(recursive: true);
          final legacyFile = File('${folder.path}/draft.json');
          await legacyFile.writeAsString(
            jsonEncode({'version': 2, 'content': '只读目录里的旧草稿'}),
          );
          // Block index creation by placing a directory at drafts.json's path?
          // Better: put a directory named drafts.json would make existsSync
          // false for File; instead simulate failure with a read-only folder.
          await Process.run('chmod', ['555', folder.path]);
          addTearDown(() async {
            await Process.run('chmod', ['755', folder.path]);
          });

          final firstList = await storage.list('legacy-readonly');
          final secondList = await storage.list('legacy-readonly');
          expect(firstList, hasLength(1));
          expect(firstList.single.id, secondList.single.id);

          final loaded = await storage.read(
            'legacy-readonly',
            firstList.single.id,
          );
          expect(loaded?.content, '只读目录里的旧草稿');

          await Process.run('chmod', ['755', folder.path]);
          await storage.delete('legacy-readonly', firstList.single.id);
          expect(await storage.list('legacy-readonly'), isEmpty);
        },
      );

      test(
        'preserves draft text when the stored attachment file is missing',
        () async {
          final saved = await storage.write(
            'author',
            StoredStatusDraft(
              content: '完好的正文',
              updatedAt: DateTime.utc(2026, 12, 29, 10),
              photoPath: '/tmp/photo.png',
              photoBytes: Uint8List.fromList([1, 2, 3]),
            ),
          );
          await File(saved.photoPath!).delete();

          final listed = await storage.list('author');
          expect(listed.single.content, '完好的正文');
          expect(listed.single.photoPath, isNull);

          final restored = (await storage.read('author', saved.id))!;
          expect(restored.content, '完好的正文');
          expect(restored.photoPath, isNull);
          expect(restored.photoBytes, isNull);
        },
      );
    });

    group('concurrency', () {
      test('serializes concurrent writes so no new draft is lost', () async {
        final results = await Future.wait([
          storage.write(
            'author',
            StoredStatusDraft(
              content: '并发草稿一',
              updatedAt: DateTime.utc(2026, 12, 29, 10),
            ),
          ),
          storage.write(
            'author',
            StoredStatusDraft(
              content: '并发草稿二',
              updatedAt: DateTime.utc(2026, 12, 29, 11),
            ),
          ),
        ]);

        final listed = await storage.list('author');
        expect(listed.map((d) => d.id), [results[1].id, results[0].id]);
        expect(listed.map((d) => d.content), ['并发草稿二', '并发草稿一']);
      });

      test(
        'serializes concurrent delete of the last draft with a new write',
        () async {
          final first = await storage.write(
            'author',
            StoredStatusDraft(
              content: '即将删除',
              updatedAt: DateTime.utc(2026, 12, 29, 10),
            ),
          );

          late StoredStatusDraft second;
          await Future.wait([
            storage.delete('author', first.id),
            storage
                .write(
                  'author',
                  StoredStatusDraft(
                    content: '同时写入',
                    updatedAt: DateTime.utc(2026, 12, 29, 11),
                  ),
                )
                .then((value) => second = value),
          ]);

          final listed = await storage.list('author');
          expect(listed.map((d) => d.id), [second.id]);
          expect(listed.single.content, '同时写入');
        },
      );

      test('serializes concurrent delete of a sibling with a new write without '
          'resurrecting the deleted draft', () async {
        final first = await storage.write(
          'author',
          StoredStatusDraft(
            content: '保留草稿',
            updatedAt: DateTime.utc(2026, 12, 29, 9),
          ),
        );
        final toDelete = await storage.write(
          'author',
          StoredStatusDraft(
            content: '删除草稿',
            updatedAt: DateTime.utc(2026, 12, 29, 10),
          ),
        );

        late StoredStatusDraft added;
        await Future.wait([
          storage.delete('author', toDelete.id),
          storage
              .write(
                'author',
                StoredStatusDraft(
                  content: '新增草稿',
                  updatedAt: DateTime.utc(2026, 12, 29, 11),
                ),
              )
              .then((value) => added = value),
        ]);

        final listed = await storage.list('author');
        expect(listed.map((d) => d.id), [added.id, first.id]);
      });
    });

    group('recovery, versioning, and temp cleanup', () {
      test(
        'skips corrupt entries while keeping valid drafts accessible',
        () async {
          final folder = accountFolder('author');
          await folder.create(recursive: true);
          await File('${folder.path}/drafts.json').writeAsString(
            jsonEncode({
              'version': 3,
              'drafts': [
                {
                  'id': 'good-1',
                  'content': '正常草稿',
                  'updatedAt': '2026-12-29T12:00:00.000Z',
                },
                {'id': '', 'content': '坏 ID', 'updatedAt': 'not-a-date'},
                {
                  'id': 'bad-ext',
                  'content': '未知格式',
                  'updatedAt': '2026-12-29T11:00:00.000Z',
                  'extension': 'webp',
                  'attachmentFile': 'attachment_x.webp',
                },
                'not-a-map',
              ],
            }),
          );

          final listed = await storage.list('author');
          expect(listed.map((d) => d.id), ['good-1']);
          expect(listed.single.content, '正常草稿');
          expect((await storage.read('author', 'good-1'))?.content, '正常草稿');
        },
      );

      test(
        'quarantines truncated drafts.json and recovers for future writes',
        () async {
          final folder = accountFolder('author');
          await folder.create(recursive: true);
          await File('${folder.path}/drafts.json')
              .writeAsString('{"version":3');

          expect(await storage.list('author'), isEmpty);

          final filesAfterRecover = folder
              .listSync()
              .whereType<File>()
              .map((f) => f.path.split(Platform.pathSeparator).last)
              .toList();
          expect(
            filesAfterRecover.any((name) => name.startsWith('drafts.corrupt.')),
            isTrue,
          );
          expect(File('${folder.path}/drafts.json').existsSync(), isFalse);

          final saved = await storage.write(
            'author',
            StoredStatusDraft(
              content: '恢复后的新草稿',
              updatedAt: DateTime.utc(2026, 12, 29, 12),
            ),
          );
          expect((await storage.list('author')).single.id, saved.id);
        },
      );

      test(
        'quarantines structurally malformed drafts.json and recovers',
        () async {
          final folder = accountFolder('author');
          await folder.create(recursive: true);
          await File(
            '${folder.path}/drafts.json',
          ).writeAsString(jsonEncode({'version': 3, 'drafts': 'not-a-list'}));

          expect(await storage.list('author'), isEmpty);
          expect(File('${folder.path}/drafts.json').existsSync(), isFalse);
        },
      );

      test(
        'refuses to overwrite or quarantine a newer index version',
        () async {
          final folder = accountFolder('future');
          await folder.create(recursive: true);
          final rawPayload = jsonEncode({
            'version': 4,
            'drafts': [
              {
                'id': 'future-1',
                'content': '未来版本',
                'updatedAt': '2026-12-29T12:00:00.000Z',
                'futureField': true,
              },
            ],
          });
          final indexFile = File('${folder.path}/drafts.json');
          await indexFile.writeAsString(rawPayload);

          await expectLater(storage.list('future'), throwsFormatException);
          await expectLater(
            storage.write(
              'future',
              StoredStatusDraft(
                content: '不应覆盖',
                updatedAt: DateTime.utc(2026, 12, 29, 13),
              ),
            ),
            throwsFormatException,
          );
          expect(await indexFile.readAsString(), rawPayload);
        },
      );

      test('cleans up leftover drafts and attachment tmp files', () async {
        final folder = accountFolder('author');
        await folder.create(recursive: true);
        final staleIndexTmp = File('${folder.path}/drafts_orphan.tmp');
        final stalePhotoTmp = File('${folder.path}/attachment_orphan.tmp');
        await staleIndexTmp.writeAsString('partial');
        await stalePhotoTmp.writeAsBytes([1, 2, 3]);

        await storage.write(
          'author',
          StoredStatusDraft(
            content: '正常写入',
            updatedAt: DateTime.utc(2026, 12, 29, 12),
          ),
        );

        expect(staleIndexTmp.existsSync(), isFalse);
        expect(stalePhotoTmp.existsSync(), isFalse);
      });
    });

    group('delete and validation', () {
      test(
        'deletes one draft and removes its attachment while keeping siblings',
        () async {
          final first = await storage.write(
            'author',
            StoredStatusDraft(
              content: '第一条',
              updatedAt: DateTime.utc(2026, 12, 29, 10),
              photoPath: '/a.jpg',
              photoBytes: Uint8List.fromList([1]),
            ),
          );
          final second = await storage.write(
            'author',
            StoredStatusDraft(
              content: '第二条',
              updatedAt: DateTime.utc(2026, 12, 29, 11),
              photoPath: '/b.jpg',
              photoBytes: Uint8List.fromList([2]),
            ),
          );

          await storage.delete('author', first.id);
          await storage.delete('author', 'non-existent');

          expect(File(first.photoPath!).existsSync(), isFalse);
          expect(File(second.photoPath!).existsSync(), isTrue);
          final remaining = await storage.list('author');
          expect(remaining.map((draft) => draft.id), [second.id]);

          await storage.delete('author', second.id);
          expect(await storage.list('author'), isEmpty);
          expect(File(second.photoPath!).existsSync(), isFalse);
        },
      );

      test('isolates accounts and clears only the requested account', () async {
        await storage.write(
          '../first',
          StoredStatusDraft(
            content: '甲',
            updatedAt: DateTime.utc(2026, 12, 29, 10),
          ),
        );
        await storage.write(
          'second',
          StoredStatusDraft(
            content: '乙',
            updatedAt: DateTime.utc(2026, 12, 29, 10),
          ),
        );

        await storage.deleteAll('../first');
        await storage.deleteAll('../first');

        expect(await storage.list('../first'), isEmpty);
        expect((await storage.list('second')).single.content, '乙');
      });

      test('rejects empty accountId or draftId', () async {
        await storage.write(
          'keep',
          StoredStatusDraft(
            content: '保留',
            updatedAt: DateTime.utc(2026, 12, 29, 10),
          ),
        );
        await expectLater(storage.list('   '), throwsArgumentError);
        await expectLater(storage.read('', 'id'), throwsArgumentError);
        await expectLater(storage.read('keep', '  '), throwsArgumentError);
        await expectLater(storage.delete('keep', ''), throwsArgumentError);
        await expectLater(storage.deleteAll(''), throwsArgumentError);
        await expectLater(
          storage.write(
            '',
            StoredStatusDraft(
              content: 'bad',
              updatedAt: DateTime.utc(2026, 12, 29, 10),
            ),
          ),
          throwsArgumentError,
        );
        expect((await storage.list('keep')).single.content, '保留');
      });

      test('rejects unsupported draft photo extensions on write', () async {
        await expectLater(
          storage.write(
            'author',
            StoredStatusDraft(
              content: 'heic',
              updatedAt: DateTime.utc(2026, 12, 29, 10),
              photoPath: '/tmp/photo.heic',
              photoBytes: Uint8List.fromList([1, 2, 3]),
            ),
          ),
          throwsFormatException,
        );
      });
    });
  });
}
