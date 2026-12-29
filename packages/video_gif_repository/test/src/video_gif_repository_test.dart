import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';
import 'package:video_gif_repository/video_gif_repository.dart';
import 'package:video_media_client/video_media_client.dart';

class _MockVideoMediaClient extends Mock implements VideoMediaClient;

void main() {
  group(VideoGifRepository, () {
    late VideoMediaClient mediaClient;
    late Directory tempDir;
    late VideoGifRepository subject;

    setUp(() async {
      mediaClient = _MockVideoMediaClient();
      tempDir = await Directory.systemTemp.createTemp('video-gif-repo-test-');
      subject = VideoGifRepository(
        mediaClient: mediaClient,
        temporaryDirectoryProvider: () async => tempDir,
      );
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    group('loadVideoInfo', () {
      test('transforms $VideoMetadata into $VideoClipInfo', () async {
        when(() => mediaClient.getMetadata('/video.mp4')).thenAnswer(
          (_) async => const VideoMetadata(
            durationMs: 12000,
            width: 1080,
            height: 1920,
            frameRate: 30,
          ),
        );

        final info = await subject.loadVideoInfo('/video.mp4');

        expect(
          info,
          equals(
            const VideoClipInfo(
              path: '/video.mp4',
              duration: Duration(seconds: 12),
              width: 1080,
              height: 1920,
              frameRate: 30,
            ),
          ),
        );
        verify(() => mediaClient.getMetadata('/video.mp4')).called(1);
      });

      test('throws $VideoGifLoadFailure when metadata is invalid', () {
        when(() => mediaClient.getMetadata('/bad.mp4')).thenAnswer(
          (_) async =>
              const VideoMetadata(durationMs: 0, width: 1080, height: 1920),
        );

        expect(
          () => subject.loadVideoInfo('/bad.mp4'),
          throwsA(isA<VideoGifLoadFailure>()),
        );
      });
    });

    group('loadThumbnails', () {
      test('requests evenly spaced timestamps and maps thumbnails', () async {
        when(
          () => mediaClient.extractThumbnails(
            videoPath: '/video.mp4',
            timestampsMs: any(named: 'timestampsMs'),
            maxHeight: 220,
          ),
        ).thenAnswer(
          (_) async => [
            VideoThumbnail(
              timestampMs: 1250,
              bytes: Uint8List.fromList([1, 2]),
            ),
            VideoThumbnail(
              timestampMs: 3750,
              bytes: Uint8List.fromList([3, 4]),
            ),
          ],
        );

        final thumbnails = await subject.loadThumbnails(
          videoPath: '/video.mp4',
          duration: const Duration(seconds: 5),
          count: 2,
        );

        expect(thumbnails, hasLength(2));
        expect(thumbnails.first.timestamp, const Duration(milliseconds: 1250));
        verify(
          () => mediaClient.extractThumbnails(
            videoPath: '/video.mp4',
            timestampsMs: [1250, 3750],
            maxHeight: 220,
          ),
        ).called(1);
      });
    });

    group('loadThumbnailsAtTimestamps', () {
      test('requests exact timestamps at the requested resolution', () async {
        when(
          () => mediaClient.extractThumbnails(
            videoPath: '/video.mp4',
            timestampsMs: const [500, 2500],
            maxHeight: 240,
          ),
        ).thenAnswer(
          (_) async => [
            VideoThumbnail(timestampMs: 500, bytes: Uint8List.fromList([9, 8])),
            VideoThumbnail(
              timestampMs: 2500,
              bytes: Uint8List.fromList([7, 6]),
            ),
          ],
        );

        final thumbnails = await subject.loadThumbnailsAtTimestamps(
          videoPath: '/video.mp4',
          timestamps: const [
            Duration(milliseconds: 500),
            Duration(milliseconds: 2500),
          ],
          maxHeight: 240,
        );

        expect(thumbnails, hasLength(2));
        expect(thumbnails.last.timestamp, const Duration(milliseconds: 2500));
      });
    });

    group('generateGif', () {
      const clipInfo = VideoClipInfo(
        path: '/clip.mp4',
        duration: Duration(seconds: 10),
        width: 1280,
        height: 720,
        frameRate: 30,
      );

      test('throws $VideoGifInvalidRangeFailure when range exceeds 5s', () {
        expect(
          () => subject.generateGif(
            videoInfo: clipInfo,
            start: Duration.zero,
            end: const Duration(seconds: 6),
          ),
          throwsA(isA<VideoGifInvalidRangeFailure>()),
        );
      });

      test('encodes GIF within budget and deletes temp RGB file', () async {
        final rawFile = File('${tempDir.path}/raw.rgb');
        const width = 160;
        const height = 90;
        const frameCount = 10;
        final random = math.Random(7);
        final rgb = Uint8List(frameCount * width * height * 3);
        for (var i = 0; i < rgb.length; i++) {
          rgb[i] = random.nextInt(256);
        }
        await rawFile.writeAsBytes(rgb, flush: true);

        when(
          () => mediaClient.extractRgbFrames(
            videoPath: '/clip.mp4',
            startMs: 1000,
            endMs: 3000,
            fps: 15,
            maxDimension: 720,
          ),
        ).thenAnswer(
          (_) async => ExtractedVideoFrames(
            width: width,
            height: height,
            timestampsMs: List<int>.generate(frameCount, (i) => 1000 + i * 200),
            framesFilePath: rawFile.path,
          ),
        );

        // Constrain budget tightly so adaptive Lanczos scaling + binary
        // refinement must engage.
        const tightBudget = 60000;
        final result = await subject.generateGif(
          videoInfo: clipInfo,
          start: const Duration(seconds: 1),
          end: const Duration(seconds: 3),
          maxBytes: tightBudget,
        );

        expect(result.bytes.length, lessThanOrEqualTo(tightBudget));
        expect(result.filePath.endsWith('.gif'), isTrue);
        expect(File(result.filePath).existsSync(), isTrue);
        expect(rawFile.existsSync(), isFalse);

        final decoded = img.decodeGif(result.bytes);
        expect(decoded, isNotNull);
        expect(decoded!.width, equals(result.width));
        expect(decoded.height, equals(result.height));
      });

      test('uses 640px extraction ceiling for 5-second clips', () async {
        final rawFile = File('${tempDir.path}/five_sec.rgb');
        const width = 64;
        const height = 36;
        const frameCount = 5;
        await rawFile.writeAsBytes(
          Uint8List(frameCount * width * height * 3),
          flush: true,
        );

        when(
          () => mediaClient.extractRgbFrames(
            videoPath: '/clip.mp4',
            startMs: 0,
            endMs: 5000,
            fps: 15,
            maxDimension: 640,
          ),
        ).thenAnswer(
          (_) async => ExtractedVideoFrames(
            width: width,
            height: height,
            timestampsMs: const [0, 1000, 2000, 3000, 4000],
            framesFilePath: rawFile.path,
          ),
        );

        final result = await subject.generateGif(
          videoInfo: clipInfo,
          start: Duration.zero,
          end: const Duration(seconds: 5),
        );

        expect(result.width, equals(width));
        expect(result.height, equals(height));
        verify(
          () => mediaClient.extractRgbFrames(
            videoPath: '/clip.mp4',
            startMs: 0,
            endMs: 5000,
            fps: 15,
            maxDimension: 640,
          ),
        ).called(1);
      });

      test('falls back to 15 fps when video frameRate is non-finite', () async {
        const clipInfo = VideoClipInfo(
          path: '/clip-inf.mp4',
          duration: Duration(seconds: 4),
          width: 640,
          height: 360,
          frameRate: double.infinity,
        );
        final rawFile = File('${tempDir.path}/clip_inf.rgb');
        const width = 32;
        const height = 24;
        await rawFile.writeAsBytes(Uint8List(2 * width * height * 3));

        when(
          () => mediaClient.extractRgbFrames(
            videoPath: '/clip-inf.mp4',
            startMs: 0,
            endMs: 2000,
            fps: 15,
            maxDimension: 640,
          ),
        ).thenAnswer(
          (_) async => ExtractedVideoFrames(
            width: width,
            height: height,
            timestampsMs: const [0, 1000],
            framesFilePath: rawFile.path,
          ),
        );

        final result = await subject.generateGif(
          videoInfo: clipInfo,
          start: Duration.zero,
          end: const Duration(seconds: 2),
        );

        expect(result.width, equals(width));
        expect(result.height, equals(height));
      });

      test(
        'prunes stale generated GIF files and preserves portrait ratio',
        () async {
          // Seed 4 old generated GIF files plus 1 unrelated GIF to verify
          // pruning trims only stale video_*.gif outputs.
          for (var i = 0; i < 4; i++) {
            final stale = File('${tempDir.path}/video_old_$i.gif');
            await stale.writeAsBytes([1, 2, 3], flush: true);
          }
          final unrelated = File('${tempDir.path}/keep.gif');
          await unrelated.writeAsBytes([4, 5, 6], flush: true);

          const portraitClip = VideoClipInfo(
            path: '/portrait.mp4',
            duration: Duration(seconds: 6),
            width: 720,
            height: 1280,
            frameRate: 30,
          );
          final rawFile = File('${tempDir.path}/portrait.rgb');
          const width = 90;
          const height = 160;
          const frameCount = 8;
          final random = math.Random(9);
          final rgb = Uint8List(frameCount * width * height * 3);
          for (var i = 0; i < rgb.length; i++) {
            rgb[i] = random.nextInt(256);
          }
          await rawFile.writeAsBytes(rgb, flush: true);

          when(
            () => mediaClient.extractRgbFrames(
              videoPath: '/portrait.mp4',
              startMs: 0,
              endMs: 2000,
              fps: 15,
              maxDimension: 720,
            ),
          ).thenAnswer(
            (_) async => ExtractedVideoFrames(
              width: width,
              height: height,
              timestampsMs: List<int>.generate(frameCount, (i) => i * 250),
              framesFilePath: rawFile.path,
            ),
          );

          final result = await subject.generateGif(
            videoInfo: portraitClip,
            start: Duration.zero,
            end: const Duration(seconds: 2),
            maxBytes: 45000,
          );

          expect(result.bytes.length, lessThanOrEqualTo(45000));
          expect(result.width / result.height, closeTo(width / height, 0.08));
          final remainingGeneratedGifs = tempDir
              .listSync()
              .whereType<File>()
              .where((f) {
                final name = f.path.split(RegExp(r'[/\\]')).last;
                return name.startsWith('video_') && name.endsWith('.gif');
              })
              .toList();
          // 3 retained stale + 1 newly written = 4 max.
          expect(remainingGeneratedGifs.length, lessThanOrEqualTo(4));
          expect(unrelated.existsSync(), isTrue);
        },
      );

      test(
        'handles tiny source videos smaller than 64px without error',
        () async {
          const tinyClip = VideoClipInfo(
            path: '/tiny.mp4',
            duration: Duration(seconds: 2),
            width: 48,
            height: 36,
            frameRate: 10,
          );
          final rawFile = File('${tempDir.path}/tiny.rgb');
          const width = 48;
          const height = 36;
          const frameCount = 6;
          final random = math.Random(17);
          final rgb = Uint8List(frameCount * width * height * 3);
          for (var i = 0; i < rgb.length; i++) {
            rgb[i] = random.nextInt(256);
          }
          await rawFile.writeAsBytes(rgb, flush: true);

          when(
            () => mediaClient.extractRgbFrames(
              videoPath: '/tiny.mp4',
              startMs: 0,
              endMs: 2000,
              fps: 10,
              maxDimension: 48,
            ),
          ).thenAnswer(
            (_) async => ExtractedVideoFrames(
              width: width,
              height: height,
              timestampsMs: List<int>.generate(frameCount, (i) => i * 200),
              framesFilePath: rawFile.path,
            ),
          );

          final result = await subject.generateGif(
            videoInfo: tinyClip,
            start: Duration.zero,
            end: const Duration(seconds: 2),
            maxBytes: 12000,
          );

          expect(result.bytes.length, lessThanOrEqualTo(12000));
          expect(result.width, lessThanOrEqualTo(48));
        },
      );
    });
  });
}
