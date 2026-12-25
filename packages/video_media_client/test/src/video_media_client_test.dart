import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:video_media_client/video_media_client.dart';

void main() {
  group(VideoMetadata, () {
    test('supports value equality', () {
      const first = VideoMetadata(
        durationMs: 5000,
        width: 1920,
        height: 1080,
        frameRate: 30,
      );
      const second = VideoMetadata(
        durationMs: 5000,
        width: 1920,
        height: 1080,
        frameRate: 30,
      );

      expect(first, equals(second));
    });
  });

  group(VideoThumbnail, () {
    test('copies input bytes so external mutation cannot change it', () {
      final source = Uint8List.fromList([1, 2, 3]);
      final thumbnail = VideoThumbnail(timestampMs: 250, bytes: source);
      source[0] = 99;

      expect(thumbnail.bytes, equals([1, 2, 3]));
      expect(() => thumbnail.bytes[0] = 4, throwsUnsupportedError);
    });
  });

  group(ExtractedVideoFrames, () {
    test('exposes frame count, bytesPerFrame, and immutable timestamps', () {
      final timestamps = [0, 67, 133];
      final frames = ExtractedVideoFrames(
        width: 10,
        height: 8,
        timestampsMs: timestamps,
        framesFilePath: '/tmp/frames.rgb',
      );
      timestamps.add(200);

      expect(frames.frameCount, equals(3));
      expect(frames.bytesPerFrame, equals(240));
      expect(frames.timestampsMs, equals([0, 67, 133]));
      expect(() => frames.timestampsMs.add(200), throwsUnsupportedError);
    });
  });

  group(VideoMediaException, () {
    test('preserves optional diagnostic messages', () {
      const metadataFailure = VideoMediaMetadataFailure('missing track');
      const frameFailure = VideoMediaFrameExtractionFailure('decode error');

      expect(metadataFailure.message, equals('missing track'));
      expect(frameFailure.message, equals('decode error'));
    });
  });
}
