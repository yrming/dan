import 'package:dan/video_gif/platform/method_channel_video_media_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_media_client/video_media_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(MethodChannelVideoMediaClient, () {
    const channel = MethodChannel('dev.yrm.dan/video_media_test');
    late MethodChannelVideoMediaClient subject;

    setUp(() {
      subject = const MethodChannelVideoMediaClient(channel: channel);
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    group('getMetadata', () {
      test('parses $VideoMetadata returned by platform channel', () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              expect(call.method, 'getMetadata');
              expect(call.arguments, {'path': '/sample.mp4'});
              return <String, Object?>{
                'durationMs': 8400,
                'width': 1080,
                'height': 1920,
                'frameRate': 29.97,
              };
            });

        final metadata = await subject.getMetadata('/sample.mp4');

        expect(
          metadata,
          equals(
            const VideoMetadata(
              durationMs: 8400,
              width: 1080,
              height: 1920,
              frameRate: 29.97,
            ),
          ),
        );
      });

      test('throws $VideoMediaMetadataFailure on platform error', () {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (_) async {
              throw PlatformException(code: 'metadata_error', message: 'bad');
            });

        expect(
          () => subject.getMetadata('/bad.mp4'),
          throwsA(isA<VideoMediaMetadataFailure>()),
        );
      });
    });

    group('extractThumbnails', () {
      test('decodes valid thumbnails from platform list response', () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              expect(call.method, 'extractThumbnails');
              expect(call.arguments, {
                'path': '/sample.mp4',
                'timestampsMs': [500, 1500],
                'maxHeight': 120,
              });
              return <Object?>[
                <String, Object?>{
                  'timestampMs': 500,
                  'bytes': Uint8List.fromList([1, 2, 3]),
                },
                <String, Object?>{
                  'timestampMs': 1500,
                  'bytes': Uint8List.fromList([4, 5]),
                },
              ];
            });

        final thumbnails = await subject.extractThumbnails(
          videoPath: '/sample.mp4',
          timestampsMs: const [500, 1500],
          maxHeight: 120,
        );

        expect(thumbnails, hasLength(2));
        expect(thumbnails.first.timestampMs, 500);
        expect(thumbnails.first.bytes, equals([1, 2, 3]));
        expect(thumbnails.last.timestampMs, 1500);
      });
    });

    group('extractRgbFrames', () {
      test('parses $ExtractedVideoFrames from platform map response', () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              expect(call.method, 'extractRgbFrames');
              expect(call.arguments, {
                'path': '/sample.mp4',
                'startMs': 1000,
                'endMs': 3000,
                'fps': 15,
                'maxDimension': 540,
              });
              return <String, Object?>{
                'width': 320,
                'height': 180,
                'timestampsMs': [1000, 1067],
                'framesFilePath': '/tmp/frames.rgb',
              };
            });

        final extracted = await subject.extractRgbFrames(
          videoPath: '/sample.mp4',
          startMs: 1000,
          endMs: 3000,
          fps: 15,
          maxDimension: 540,
        );

        expect(
          extracted,
          equals(
            ExtractedVideoFrames(
              width: 320,
              height: 180,
              timestampsMs: const [1000, 1067],
              framesFilePath: '/tmp/frames.rgb',
            ),
          ),
        );
      });

      test('throws $VideoMediaFrameExtractionFailure on null payload', () {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (_) async => null);

        expect(
          () => subject.extractRgbFrames(
            videoPath: '/sample.mp4',
            startMs: 0,
            endMs: 1000,
            fps: 15,
            maxDimension: 480,
          ),
          throwsA(isA<VideoMediaFrameExtractionFailure>()),
        );
      });
    });
  });
}
