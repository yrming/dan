import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:video_gif_repository/video_gif_repository.dart';

void main() {
  group(QuantizedPalette, () {
    test('findNearest clamps out-of-range RGB values and caches lookups', () {
      final palette = QuantizedPalette(
        reds: Uint8List.fromList([0, 255, 0]),
        greens: Uint8List.fromList([0, 0, 255]),
        blues: Uint8List.fromList([0, 0, 0]),
      );

      expect(palette.length, equals(3));
      expect(palette.findNearest(-20, -10, -5), equals(0));
      expect(palette.findNearest(300, 10, 5), equals(1));
      // Second call exercises the 15-bit LUT cache path.
      expect(palette.findNearest(300, 10, 5), equals(1));
      expect(palette.findNearest(10, 250, 0), equals(2));
    });

    test('buildCloseNeighbors respects maxL1Distance and maxNeighbors', () {
      final palette = QuantizedPalette(
        reds: Uint8List.fromList([100, 104, 108, 112, 240]),
        greens: Uint8List.fromList([100, 100, 100, 100, 240]),
        blues: Uint8List.fromList([100, 100, 100, 100, 240]),
      );

      expect(
        palette.buildCloseNeighbors(maxL1Distance: 0),
        everyElement(isEmpty),
      );

      final neighbors = palette.buildCloseNeighbors(
        maxL1Distance: 18,
        maxNeighbors: 2,
      );
      expect(neighbors[0], equals([1, 2]));
      expect(neighbors[4], isEmpty);
    });
  });

  group(WuQuantizer, () {
    test('returns a fallback black palette for empty pixel buffers', () {
      final palette = WuQuantizer.quantize(
        packedRgbFrames: Uint8List(0),
        maxColors: 16,
      );

      expect(palette.length, equals(1));
      expect(palette.reds.single, equals(0));
      expect(palette.greens.single, equals(0));
      expect(palette.blues.single, equals(0));
    });

    test('caps palette size at maxColors and supports subsampling', () {
      final rgb = Uint8List(256 * 3);
      for (var i = 0; i < 256; i++) {
        rgb[i * 3] = i;
        rgb[i * 3 + 1] = 255 - i;
        rgb[i * 3 + 2] = (i * 3) % 256;
      }

      final palette = WuQuantizer.quantize(
        packedRgbFrames: rgb,
        maxColors: 16,
        maxSamples: 64,
      );

      expect(palette.length, inInclusiveRange(1, 16));
    });

    test(
      'quantizeMotionWeighted handles empty, single, and multi-frame clips',
      () {
        expect(
          WuQuantizer.quantizeMotionWeighted(
            packedRgbFrames: Uint8List(0),
            bytesPerFrame: 12,
            startFrame: 0,
            endFrame: 0,
            maxColors: 8,
          ).length,
          equals(1),
        );

        const width = 8;
        const height = 8;
        const bytesPerFrame = width * height * 3;
        const frameCount = 3;
        final packed = Uint8List(frameCount * bytesPerFrame);
        for (var f = 0; f < frameCount; f++) {
          for (var i = 0; i < width * height; i++) {
            final offset = f * bytesPerFrame + i * 3;
            final isMovingForeground = i == f * 4;
            packed[offset] = isMovingForeground ? 245 : 30;
            packed[offset + 1] = isMovingForeground ? 40 : 60;
            packed[offset + 2] = isMovingForeground ? 20 : 90;
          }
        }

        final singleFramePalette = WuQuantizer.quantizeMotionWeighted(
          packedRgbFrames: packed,
          bytesPerFrame: bytesPerFrame,
          startFrame: 0,
          endFrame: 1,
          maxColors: 8,
        );
        expect(singleFramePalette.length, inInclusiveRange(1, 8));

        final multiFramePalette = WuQuantizer.quantizeMotionWeighted(
          packedRgbFrames: packed,
          bytesPerFrame: bytesPerFrame,
          startFrame: 0,
          endFrame: frameCount,
          maxColors: 8,
        );
        expect(multiFramePalette.length, inInclusiveRange(2, 8));
        final fgIndex = multiFramePalette.findNearest(245, 40, 20);
        expect((multiFramePalette.reds[fgIndex] - 245).abs(), lessThan(20));
      },
    );
  });
}
