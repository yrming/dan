import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as image;
import 'package:status_repository/status_repository.dart';
import 'package:test/test.dart';

void main() {
  group(StatusPhotoUploadPreparer, () {
    late Directory directory;
    late File source;
    late StatusPhotoUploadPreparer subject;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('dan-photo-test-');
      source = File('${directory.path}/original.png');
      subject = const StatusPhotoUploadPreparer();
    });

    tearDown(() => directory.delete(recursive: true));

    group('prepare', () {
      for (final size in [100, 4194304]) {
        test('uploads $size bytes unchanged without creating a copy', () async {
          final bytes = Uint8List(size)
            ..setAll(0, image.encodePng(image.Image(width: 1, height: 1)));
          await source.writeAsBytes(bytes);
          final result = await subject.prepare(source);
          expect(result.file.path, source.path);
          expect(result.temporaryDirectory, isNull);
          await result.dispose();
          expect(await source.readAsBytes(), bytes);
        });
      }

      test(
        'compresses a large photo to at most 4 MiB and preserves the original',
        () async {
          final photo = _noisePhoto(1400, 1100);
          final bytes = image.encodePng(photo, level: 0);
          expect(bytes.length, greaterThan(4194304));
          await source.writeAsBytes(bytes);
          final result = await subject.prepare(source);
          addTearDown(result.dispose);

          expect(result.file.path, endsWith('.jpg'));
          expect(await result.file.length(), lessThanOrEqualTo(4194304));
          final decoded = image.decodeJpg(await result.file.readAsBytes())!;
          expect(decoded.width, photo.width);
          expect(decoded.height, photo.height);
          expect(await source.readAsBytes(), bytes);
          await result.dispose();
          expect(result.file.existsSync(), isFalse);
          expect(source.existsSync(), isTrue);
        },
      );

      test(
        'reduces dimensions when quality adjustment alone is insufficient',
        () async {
          subject = const StatusPhotoUploadPreparer(maxBytes: 1500);
          final photo = _noisePhoto(160, 120);
          await source.writeAsBytes(image.encodePng(photo));
          final result = await subject.prepare(source);
          addTearDown(result.dispose);
          final decoded = image.decodeJpg(await result.file.readAsBytes())!;

          expect(await result.file.length(), lessThanOrEqualTo(1500));
          expect(decoded.width, lessThan(photo.width));
          expect(decoded.width / decoded.height, closeTo(4 / 3, 0.05));
        },
      );

      for (final size in [0, 4194305]) {
        test(
          'rejects empty or undecodable oversized input with size $size',
          () async {
            final bytes = Uint8List(size);
            if (size > 0) bytes.setAll(0, [137, 80, 78, 71, 13, 10, 26, 10]);
            await source.writeAsBytes(bytes);
            await expectLater(
              subject.prepare(source),
              throwsA(isA<StatusRepositoryPhotoPreparationFailure>()),
            );
            expect(await source.length(), size);
          },
        );
      }

      test('keeps a GIF at the exact 3 MiB limit unchanged', () async {
        source = File('${directory.path}/animation.GIF');
        final bytes = Uint8List(3145728)
          ..setAll(0, image.encodeGif(image.Image(width: 1, height: 1)));
        await source.writeAsBytes(bytes);
        final result = await subject.prepare(source);
        expect(result.file.path, source.path);
        await result.dispose();
        expect(source.existsSync(), isTrue);
      });

      for (final useDefaultLimit in [true, false]) {
        test(
          'compresses GIF preserving animation, default=$useDefaultLimit',
          () async {
            source = File('${directory.path}/animation.gif');
            final animation = _noisePhoto(100, 80)
              ..loopCount = 3
              ..frameDuration = 120
              ..addFrame(_noisePhoto(100, 80)..frameDuration = 230);
            final encoded = image.encodeGif(animation);
            final limit = useDefaultLimit ? 3145728 : 5000;
            subject = StatusPhotoUploadPreparer(maxGifBytes: limit);
            final bytes = useDefaultLimit
                ? (Uint8List(3145729)..setAll(0, encoded))
                : encoded;
            await source.writeAsBytes(bytes);
            final result = await subject.prepare(source);
            addTearDown(result.dispose);
            expect(result.file.path, endsWith('.gif'));
            expect(result.file.path, isNot(source.path));
            expect(await result.file.length(), lessThanOrEqualTo(limit));
            final decoded = image.decodeGif(await result.file.readAsBytes())!;
            expect(decoded.numFrames, 2);
            expect(decoded.loopCount, 3);
            expect(decoded.frames.map((frame) => frame.frameDuration), [
              120,
              230,
            ]);
            if (!useDefaultLimit) expect(decoded.width, lessThan(100));
            expect(await source.readAsBytes(), bytes);
          },
        );
      }

      for (final name in [
        'photo.webp',
        'photo.heic',
        'photo.jpg',
        'photo.png.exe',
      ]) {
        test(
          'rejects unsupported or mismatched format $name before upload',
          () async {
            source = File('${directory.path}/$name');
            await source.writeAsBytes(
              image.encodePng(image.Image(width: 1, height: 1)),
            );
            await expectLater(
              subject.prepare(source),
              throwsA(isA<StatusRepositoryPhotoFormatFailure>()),
            );
          },
        );
      }

      test('sanitizes a missing file error', () async {
        await expectLater(
          subject.prepare(source),
          throwsA(isA<StatusRepositoryPhotoPreparationFailure>()),
        );
      });

      test(
        'losslessly strips EXIF/GPS and COM metadata from small upright JPEGs '
        'while preserving ICC profiles and the original file',
        () async {
          source = File('${directory.path}/camera.jpg');
          final photo = _noisePhoto(40, 30)
            ..exif.gpsIfd.gpsLatitude = 31.2304
            ..exif.gpsIfd.gpsLongitude = 121.4737
            ..exif.imageIfd.make = 'TestCamera'
            ..exif.imageIfd.orientation = 1;
          final rawJpeg = image.encodeJpg(photo, quality: 90);
          final withIccAndCom = _injectJpegSegments(rawJpeg, [
            // APP2 ICC_PROFILE\0 + dummy bytes (should be preserved).
            (
              marker: 0xe2,
              payload: Uint8List.fromList([
                ...'ICC_PROFILE\x00'.codeUnits,
                1,
                1,
                0,
                0,
              ]),
            ),
            // COM comment (should be stripped).
            (
              marker: 0xfe,
              payload: Uint8List.fromList('secret note'.codeUnits),
            ),
          ]);
          expect(
            image.decodeJpgExif(withIccAndCom)?.gpsIfd.gpsLatitude,
            isNotNull,
          );
          await source.writeAsBytes(withIccAndCom);

          final result = await subject.prepare(source);
          addTearDown(result.dispose);

          expect(result.file.path, isNot(source.path));
          expect(result.file.path, endsWith('.jpg'));
          final preparedBytes = await result.file.readAsBytes();
          final strippedExif = image.decodeJpgExif(preparedBytes);
          expect(strippedExif == null || strippedExif.isEmpty, isTrue);
          expect(_hasJpegMarker(preparedBytes, 0xe1), isFalse);
          expect(_hasJpegMarker(preparedBytes, 0xfe), isFalse);
          expect(_hasJpegMarker(preparedBytes, 0xe2), isTrue);
          final decoded = image.decodeJpg(preparedBytes)!;
          expect(decoded.width, 40);
          expect(decoded.height, 30);
          // Original file remains untouched.
          expect(await source.readAsBytes(), withIccAndCom);
        },
      );

      test(
        'bakes orientation and strips EXIF/GPS for small rotated JPEGs',
        () async {
          source = File('${directory.path}/portrait.jpg');
          final photo = _noisePhoto(60, 40)
            ..exif.gpsIfd.gpsLatitude = 39.9042
            ..exif.gpsIfd.gpsLongitude = 116.4074
            ..exif.imageIfd.orientation = 6;
          final rawJpeg = image.encodeJpg(photo, quality: 90);
          expect(image.decodeJpgExif(rawJpeg)?.imageIfd.orientation, 6);
          await source.writeAsBytes(rawJpeg);

          final result = await subject.prepare(source);
          addTearDown(result.dispose);

          expect(result.file.path, isNot(source.path));
          final preparedBytes = await result.file.readAsBytes();
          final strippedExif = image.decodeJpgExif(preparedBytes);
          expect(strippedExif == null || strippedExif.isEmpty, isTrue);
          expect(_hasJpegMarker(preparedBytes, 0xe1), isFalse);
          final decoded = image.decodeJpg(preparedBytes)!;
          expect(decoded.width, 40);
          expect(decoded.height, 60);
          expect(await source.readAsBytes(), rawJpeg);
        },
      );

      test('uploads a clean small JPEG without creating a copy', () async {
        source = File('${directory.path}/clean.jpg');
        final rawJpeg = image.encodeJpg(_noisePhoto(32, 24), quality: 85);
        expect(_hasJpegMarker(rawJpeg, 0xe1), isFalse);
        await source.writeAsBytes(rawJpeg);

        final result = await subject.prepare(source);
        expect(result.file.path, source.path);
        expect(result.temporaryDirectory, isNull);
        await result.dispose();
        expect(await source.readAsBytes(), rawJpeg);
      });

      test('losslessly strips eXIf, tEXt, and tIME chunks from small PNGs '
          'while preserving alpha transparency', () async {
        source = File('${directory.path}/screenshot.png');
        final photo = image.Image(width: 16, height: 16, numChannels: 4);
        image.fill(photo, color: image.ColorRgba8(10, 200, 100, 128));
        final cleanPng = image.encodePng(photo);
        final dirtyPng = _injectPngChunks(cleanPng, [
          (type: 'eXIf', data: Uint8List.fromList([0x4d, 0x4d, 0x00, 0x2a])),
          (type: 'tEXt', data: Uint8List.fromList('GPS\x0031,121'.codeUnits)),
          (type: 'tIME', data: Uint8List.fromList([7, 234, 12, 25, 1, 2, 3])),
        ]);
        expect(_hasPngChunk(dirtyPng, 'eXIf'), isTrue);
        expect(_hasPngChunk(dirtyPng, 'tEXt'), isTrue);
        expect(_hasPngChunk(dirtyPng, 'tIME'), isTrue);
        await source.writeAsBytes(dirtyPng);

        final result = await subject.prepare(source);
        addTearDown(result.dispose);

        expect(result.file.path, isNot(source.path));
        expect(result.file.path, endsWith('.png'));
        final preparedBytes = await result.file.readAsBytes();
        expect(_hasPngChunk(preparedBytes, 'eXIf'), isFalse);
        expect(_hasPngChunk(preparedBytes, 'tEXt'), isFalse);
        expect(_hasPngChunk(preparedBytes, 'tIME'), isFalse);
        final decoded = image.decodePng(preparedBytes)!;
        expect(decoded.width, 16);
        expect(decoded.height, 16);
        expect(decoded.getPixel(0, 0).a, 128);
        expect(await source.readAsBytes(), dirtyPng);
      });
    });
  });
}

Uint8List _injectJpegSegments(
  Uint8List jpeg,
  List<({int marker, Uint8List payload})> segments,
) {
  final out = BytesBuilder()..add(jpeg.sublist(0, 2));
  for (final segment in segments) {
    final len = segment.payload.length + 2;
    out
      ..add([0xff, segment.marker, (len >> 8) & 0xff, len & 0xff])
      ..add(segment.payload);
  }
  out.add(jpeg.sublist(2));
  return out.takeBytes();
}

bool _hasJpegMarker(Uint8List bytes, int targetMarker) {
  var offset = 2;
  while (offset + 1 < bytes.length) {
    if (bytes[offset] != 0xff) break;
    while (offset < bytes.length && bytes[offset] == 0xff) {
      offset++;
    }
    if (offset >= bytes.length) break;
    final marker = bytes[offset++];
    if (marker == targetMarker) return true;
    if (marker == 0xda || marker == 0xd9) break;
    if (marker == 0x01 || (marker >= 0xd0 && marker <= 0xd8)) continue;
    if (offset + 2 > bytes.length) break;
    final len = (bytes[offset] << 8) | bytes[offset + 1];
    if (len < 2 || offset + len > bytes.length) break;
    offset += len;
  }
  return false;
}

Uint8List _injectPngChunks(
  Uint8List png,
  List<({String type, Uint8List data})> chunks,
) {
  // Insert right after the 8-byte signature + IHDR chunk.
  final ihdrLen = (png[8] << 24) | (png[9] << 16) | (png[10] << 8) | png[11];
  final insertOffset = 8 + 12 + ihdrLen;
  final out = BytesBuilder()..add(png.sublist(0, insertOffset));
  for (final chunk in chunks) {
    final len = chunk.data.length;
    out
      ..add([
        (len >> 24) & 0xff,
        (len >> 16) & 0xff,
        (len >> 8) & 0xff,
        len & 0xff,
      ])
      ..add(chunk.type.codeUnits)
      ..add(chunk.data)
      // Zeroed CRC is fine for chunk-stripper tests since chunks are stripped.
      ..add(const [0, 0, 0, 0]);
  }
  out.add(png.sublist(insertOffset));
  return out.takeBytes();
}

bool _hasPngChunk(Uint8List png, String targetType) {
  var offset = 8;
  while (offset + 12 <= png.length) {
    final len =
        (png[offset] << 24) |
        (png[offset + 1] << 16) |
        (png[offset + 2] << 8) |
        png[offset + 3];
    if (len < 0 || offset + 12 + len > png.length) break;
    final type = String.fromCharCodes(png, offset + 4, offset + 8);
    if (type == targetType) return true;
    offset += 12 + len;
    if (type == 'IEND') break;
  }
  return false;
}

image.Image _noisePhoto(int width, int height) {
  final random = Random(42);
  final photo = image.Image(width: width, height: height);
  for (final pixel in photo) {
    pixel.setRgb(random.nextInt(256), random.nextInt(256), random.nextInt(256));
  }
  return photo;
}
