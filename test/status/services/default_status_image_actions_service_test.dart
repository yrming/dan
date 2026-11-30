import 'package:dan/status/services/default_status_image_actions_service.dart';
import 'package:dan/status/services/status_image_actions_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:share_plus/share_plus.dart';

class _MockCacheManager extends Mock implements CacheManager;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(DefaultStatusImageActionsService, () {
    late DefaultStatusImageActionsService service;
    late List<ShareParams> shares;
    late List<MethodCall> galleryCalls;
    late Uint8List bytes;
    late bool hasPermission;
    late bool grantsPermission;
    late bool failsToSave;
    const galleryChannel = MethodChannel('gal');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    setUp(() {
      shares = [];
      galleryCalls = [];
      bytes = Uint8List.fromList([137, 80, 78, 71]);
      hasPermission = true;
      grantsPermission = true;
      failsToSave = false;
      service = DefaultStatusImageActionsService(
        cacheManager: _MockCacheManager(),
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
  });
}
