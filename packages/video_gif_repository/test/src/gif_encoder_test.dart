import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:test/test.dart';
import 'package:video_gif_repository/video_gif_repository.dart';

void main() {
  group(WuQuantizer, () {
    test('reproduces distinct colors accurately within maxColors', () {
      // 4 distinct solid color blocks.
      final rgb = Uint8List(4 * 16 * 3);
      final colors = [
        [255, 0, 0],
        [0, 220, 40],
        [20, 80, 255],
        [240, 230, 30],
      ];
      var offset = 0;
      for (final color in colors) {
        for (var i = 0; i < 16; i++) {
          rgb[offset++] = color[0];
          rgb[offset++] = color[1];
          rgb[offset++] = color[2];
        }
      }

      final palette = WuQuantizer.quantize(packedRgbFrames: rgb, maxColors: 16);

      expect(palette.length, lessThanOrEqualTo(16));
      for (final color in colors) {
        final idx = palette.findNearest(color[0], color[1], color[2]);
        expect((palette.reds[idx] - color[0]).abs(), lessThanOrEqualTo(8));
        expect((palette.greens[idx] - color[1]).abs(), lessThanOrEqualTo(8));
        expect((palette.blues[idx] - color[2]).abs(), lessThanOrEqualTo(8));
      }
    });
  });

  group(VideoGifEncoder, () {
    test('encodes a multi-frame gradient animation that decodes cleanly', () {
      const width = 48;
      const height = 36;
      const frameCount = 6;
      final rgb = _buildMovingBallFrames(
        width: width,
        height: height,
        frameCount: frameCount,
      );

      final encoded = VideoGifEncoder.encode(
        packedRgbFrames: rgb,
        width: width,
        height: height,
        frameDelaysCs: List<int>.filled(frameCount, 7),
      );

      // GIF89a signature.
      expect(
        String.fromCharCodes(encoded.bytes.sublist(0, 6)),
        equals('GIF89a'),
      );
      expect(encoded.width, equals(width));
      expect(encoded.height, equals(height));
      expect(encoded.frameCount, equals(frameCount));

      // Round-trip decode with package:image to prove GIF89a + LZW validity.
      final decoded = img.decodeGif(encoded.bytes);
      expect(decoded, isNotNull);
      expect(decoded!.width, equals(width));
      expect(decoded.height, equals(height));
      expect(decoded.numFrames, equals(frameCount));
      expect(decoded.loopCount, equals(0));
    });

    test('merges consecutive identical frames to save bytes', () {
      const width = 24;
      const height = 24;
      const frameCount = 5;
      final singleFrame = Uint8List(width * height * 3);
      for (var i = 0; i < singleFrame.length; i += 3) {
        singleFrame[i] = 40;
        singleFrame[i + 1] = 180;
        singleFrame[i + 2] = 110;
      }
      final packed = Uint8List(frameCount * singleFrame.length);
      for (var f = 0; f < frameCount; f++) {
        packed.setAll(f * singleFrame.length, singleFrame);
      }

      final encoded = VideoGifEncoder.encode(
        packedRgbFrames: packed,
        width: width,
        height: height,
        frameDelaysCs: List<int>.filled(frameCount, 10),
      );

      expect(encoded.frameCount, equals(1));
      final decoder = img.GifDecoder();
      final info = decoder.startDecode(encoded.bytes);
      expect(info, isNotNull);
      expect(info!.numFrames, equals(1));
      expect(info.frames.first.duration, equals(50));
    });

    test('handles large LZW code tables across high-entropy frames', () {
      const width = 120;
      const height = 90;
      const frameCount = 4;
      final random = math.Random(42);
      final packed = Uint8List(frameCount * width * height * 3);
      for (var i = 0; i < packed.length; i++) {
        packed[i] = random.nextInt(256);
      }

      final encoded = VideoGifEncoder.encode(
        packedRgbFrames: packed,
        width: width,
        height: height,
        frameDelaysCs: const [8, 8, 8, 8],
        temporalThreshold: 0,
      );

      final decoded = img.decodeGif(encoded.bytes);
      expect(decoded, isNotNull);
      expect(decoded!.numFrames, equals(frameCount));
      expect(decoded.width, equals(width));
      expect(decoded.height, equals(height));
    });

    test(
      'assigns local color tables on hard scene cuts and decodes cleanly',
      () {
        const width = 48;
        const height = 36;
        const frameCount = 8;
        const bytesPerFrame = width * height * 3;
        final packed = Uint8List(frameCount * bytesPerFrame);

        for (var f = 0; f < frameCount; f++) {
          final isSecondScene = f >= 4;
          for (var y = 0; y < height; y++) {
            for (var x = 0; x < width; x++) {
              final offset = f * bytesPerFrame + (y * width + x) * 3;
              if (!isSecondScene) {
                // Warm sunset scene.
                packed[offset] = 240;
                packed[offset + 1] = (40 + x * 3 + f * 5).clamp(0, 255);
                packed[offset + 2] = (20 + y * 2).clamp(0, 255);
              } else {
                // Cool underwater scene.
                packed[offset] = (10 + y).clamp(0, 255);
                packed[offset + 1] = (140 + x * 2 + f * 3).clamp(0, 255);
                packed[offset + 2] = 245;
              }
            }
          }
        }

        final encoded = VideoGifEncoder.encode(
          packedRgbFrames: packed,
          width: width,
          height: height,
          frameDelaysCs: List<int>.filled(frameCount, 8),
        );

        final decoded = img.decodeGif(encoded.bytes);
        expect(decoded, isNotNull);
        expect(decoded!.numFrames, equals(frameCount));

        // Verify first scene stays warm red and second scene stays cool blue.
        final firstScenePixel = decoded.frames.first.getPixel(10, 10);
        expect(firstScenePixel.r, greaterThan(200));
        expect(firstScenePixel.b, lessThan(80));

        final secondScenePixel = decoded.frames[4].getPixel(10, 10);
        expect(secondScenePixel.b, greaterThan(200));
        expect(secondScenePixel.r, lessThan(60));
      },
    );

    test('lossy LZW reduces file size on textured frames and stays valid', () {
      const width = 80;
      const height = 60;
      const frameCount = 6;
      const bytesPerFrame = width * height * 3;
      final packed = Uint8List(frameCount * bytesPerFrame);
      final random = math.Random(123);

      // Subtle noisy gradient (typical smartphone camera sensor grain).
      for (var f = 0; f < frameCount; f++) {
        for (var y = 0; y < height; y++) {
          for (var x = 0; x < width; x++) {
            final o = f * bytesPerFrame + (y * width + x) * 3;
            packed[o] = (60 + x * 2 + random.nextInt(14) - 7).clamp(0, 255);
            packed[o + 1] = (80 + y * 2 + random.nextInt(14) - 7).clamp(0, 255);
            packed[o + 2] = (120 + f * 8 + random.nextInt(14) - 7).clamp(
              0,
              255,
            );
          }
        }
      }

      final lossless = VideoGifEncoder.encode(
        packedRgbFrames: packed,
        width: width,
        height: height,
        frameDelaysCs: List<int>.filled(frameCount, 8),
        temporalThreshold: 0,
      );
      final lossy = VideoGifEncoder.encode(
        packedRgbFrames: packed,
        width: width,
        height: height,
        frameDelaysCs: List<int>.filled(frameCount, 8),
        temporalThreshold: 0,
        lzwLossyTolerance: 18,
      );

      expect(lossy.bytes.length, lessThan(lossless.bytes.length));
      final decoded = img.decodeGif(lossy.bytes);
      expect(decoded, isNotNull);
      expect(decoded!.numFrames, equals(frameCount));
    });

    test(
      'emits eoiCode at bumped codeSize when LZW ends on exact boundary',
      () {
        // With maxColors = 127 (minCodeSize = 7), 127 distinct pixel pairs
        // produce 126 misses, ending at nextCode == 256 (8->9 bit edge).
        const width = 127;
        const height = 1;
        final packed = Uint8List(width * height * 3);
        for (var i = 0; i < width; i++) {
          packed[i * 3] = (i * 2) % 256;
          packed[i * 3 + 1] = (i * 5) % 256;
          packed[i * 3 + 2] = (i * 7) % 256;
        }

        final encoded = VideoGifEncoder.encode(
          packedRgbFrames: packed,
          width: width,
          height: height,
          frameDelaysCs: const [10],
          maxColors: 127,
          temporalThreshold: 0,
        );

        final decoded = img.decodeGif(encoded.bytes);
        expect(decoded, isNotNull);
        expect(decoded!.width, equals(width));
        expect(decoded.height, equals(height));
      },
    );
  });
}

Uint8List _buildMovingBallFrames({
  required int width,
  required int height,
  required int frameCount,
}) {
  final bytesPerFrame = width * height * 3;
  final data = Uint8List(frameCount * bytesPerFrame);
  for (var f = 0; f < frameCount; f++) {
    final cx = 8 + (f * (width - 16) / math.max(1, frameCount - 1));
    final cy = height / 2;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final offset = f * bytesPerFrame + (y * width + x) * 3;
        final dx = x - cx;
        final dy = y - cy;
        if (dx * dx + dy * dy <= 36) {
          data[offset] = 240;
          data[offset + 1] = 60;
          data[offset + 2] = 50;
        } else {
          data[offset] = (x * 255 ~/ width).clamp(0, 255);
          data[offset + 1] = (y * 255 ~/ height).clamp(0, 255);
          data[offset + 2] = 160;
        }
      }
    }
  }
  return data;
}
