import 'package:dan/status/services/default_status_image_actions_service.dart';
import 'package:dan/status/services/status_image_actions_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/file.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:share_plus/share_plus.dart';

class _MockCacheManager extends Mock implements CacheManager;

class _FakeCachedFile extends Fake implements File {
  new(this.path);

  @override
  final String path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(DefaultStatusImageActionsService, () {
    late CacheManager cacheManager;
    late DefaultStatusImageActionsService service;
    late List<ShareParams> shares;
    late List<MethodCall> galleryCalls;
    late Uint8List bytes;
    late bool hasPermission;
    late bool grantsPermission;
    late bool failsToSave;
    const imageUrl = 'https://example.com/photo.jpg';
    const galleryChannel = MethodChannel('gal');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    setUp(() {
      cacheManager = _MockCacheManager();
      shares = [];
      galleryCalls = [];
      bytes = Uint8List.fromList([137, 80, 78, 71]);
      hasPermission = true;
      grantsPermission = true;
      failsToSave = false;
      service = DefaultStatusImageActionsService(
        cacheManager: cacheManager,
        shareImage: (params) async {
          shares.add(params);
          return const ShareResult('', ShareResultStatus.success);
        },
      );
      messenger.setMockMethodCallHandler(galleryChannel, (call) async {
        galleryCalls.add(call);
        switch (call.method) {
          case 'hasPermission':
            return hasPermission;
          case 'requestPermission':
            return grantsPermission;
          case 'putImage':
          case 'putImageBytes':
            if (failsToSave) throw PlatformException(code: 'unexpected');
            return null;
        }
        throw StateError('Unexpected gallery call: ${call.method}');
      });
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(galleryChannel, null);
    });

    group('share', () {
      test('shares the cached image file with sharePositionOrigin', () async {
        final file = _FakeCachedFile('/cached/photo.jpg');
        when(() => cacheManager.getSingleFile(imageUrl))
            .thenAnswer((_) async => file);
        const anchor = Rect.fromLTWH(50, 80, 1, 1);

        await service.share(imageUrl, sharePositionOrigin: anchor);

        final params = shares.single;
        expect(params.sharePositionOrigin, anchor);
        expect(params.files!.single.path, '/cached/photo.jpg');
        expect(galleryCalls, isEmpty);
      });

      test('throws $StatusImageShareFailure when cache lookup fails', () async {
        when(() => cacheManager.getSingleFile(imageUrl))
            .thenThrow(Exception('network'));

        await expectLater(
          service.share(imageUrl),
          throwsA(isA<StatusImageShareFailure>()),
        );
      });
    });

    group('saveToGallery', () {
      for (final alreadyGranted in [false, true]) {
        test('saves the cached image file after permission check '
            '(already granted: $alreadyGranted)', () async {
          final file = _FakeCachedFile('/cached/photo.jpg');
          when(() => cacheManager.getSingleFile(imageUrl))
              .thenAnswer((_) async => file);
          hasPermission = alreadyGranted;

          await service.saveToGallery(imageUrl);

          expect(galleryCalls.first.method, 'hasPermission');
          final save = galleryCalls.singleWhere(
            (call) => call.method == 'putImage',
          );
          expect(save.arguments, {'path': '/cached/photo.jpg', 'album': null});
        });
      }

      test(
        'throws $StatusImageGallerySaveFailure when permission denied',
        () async {
          final file = _FakeCachedFile('/cached/photo.jpg');
          when(() => cacheManager.getSingleFile(imageUrl))
              .thenAnswer((_) async => file);
          hasPermission = false;
          grantsPermission = false;

          await expectLater(
            service.saveToGallery(imageUrl),
            throwsA(isA<StatusImageGallerySaveFailure>()),
          );
        },
      );

      test(
        'throws $StatusImageGallerySaveFailure when putImage fails',
        () async {
          final file = _FakeCachedFile('/cached/photo.jpg');
          when(() => cacheManager.getSingleFile(imageUrl))
              .thenAnswer((_) async => file);
          failsToSave = true;

          await expectLater(
            service.saveToGallery(imageUrl),
            throwsA(isA<StatusImageGallerySaveFailure>()),
          );
        },
      );
    });

    group('sharePng', () {
      test('shares PNG bytes with a filename and iPad anchor', () async {
        const anchor = Rect.fromLTWH(100, 200, 1, 1);
        await service.sharePng(bytes, sharePositionOrigin: anchor);

        final params = shares.single;
        expect(params.sharePositionOrigin, anchor);
        expect(params.fileNameOverrides, ['status.png']);
        expect(params.files!.single.mimeType, 'image/png');
        expect(await params.files!.single.readAsBytes(), bytes);
        expect(galleryCalls, isEmpty);
      });

      test('rejects empty data before opening the share sheet', () async {
        await expectLater(
          service.sharePng(Uint8List(0)),
          throwsA(isA<StatusImageShareFailure>()),
        );
        expect(shares, isEmpty);
      });

      test('reports platform sharing failures', () async {
        service = DefaultStatusImageActionsService(
          cacheManager: _MockCacheManager(),
          shareImage: (_) async => throw PlatformException(code: 'share'),
        );
        await expectLater(
          service.sharePng(bytes),
          throwsA(isA<StatusImageShareFailure>()),
        );
      });
    });

    group('savePngToGallery', () {
      for (final alreadyGranted in [false, true]) {
        test('saves the PNG after permission is granted '
            '(already granted: $alreadyGranted)', () async {
          hasPermission = alreadyGranted;
          await service.savePngToGallery(bytes);

          expect(galleryCalls.first.method, 'hasPermission');
          expect(
            galleryCalls.where((call) => call.method == 'requestPermission'),
            isNotEmpty,
          );
          final save = galleryCalls.singleWhere(
            (call) => call.method == 'putImageBytes',
          );
          expect(save.arguments, {
            'bytes': bytes,
            'name': 'status',
            'album': null,
          });
          expect(shares, isEmpty);
        });
      }

      test('does not save when gallery permission is denied', () async {
        hasPermission = false;
        grantsPermission = false;
        await expectLater(
          service.savePngToGallery(bytes),
          throwsA(isA<StatusImageGallerySaveFailure>()),
        );
        expect(galleryCalls.map((call) => call.method), [
          'hasPermission',
          'requestPermission',
        ]);
      });

      test('reports gallery writing failures', () async {
        failsToSave = true;
        await expectLater(
          service.savePngToGallery(bytes),
          throwsA(isA<StatusImageGallerySaveFailure>()),
        );
      });

      test('rejects empty data before requesting permission', () async {
        await expectLater(
          service.savePngToGallery(Uint8List(0)),
          throwsA(isA<StatusImageGallerySaveFailure>()),
        );
        expect(galleryCalls, isEmpty);
      });
    });

    group('evictCachedImage', () {
      test('removes the cached file through the cache manager', () async {
        when(() => cacheManager.removeFile(imageUrl)).thenAnswer((_) async {});

        await service.evictCachedImage(imageUrl);

        verify(() => cacheManager.removeFile(imageUrl)).called(1);
      });

      test('swallows cache manager removal errors', () async {
        when(() => cacheManager.removeFile(imageUrl))
            .thenThrow(StateError('cache error'));

        await expectLater(service.evictCachedImage(imageUrl), completes);
      });
    });
  });
}
