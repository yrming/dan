import 'dart:math' as math;
import 'dart:typed_data';

import 'package:video_gif_repository/src/wu_quantizer.dart';

/// Encodes packed RGB24 video frames into a high-quality looping GIF89a image.
///
/// Combines motion-weighted Wu color quantization, automatic scene-cut local
/// color tables, tuned serpentine Sierra-Lite dithering, temporal delta
/// transparency (`disposal = 1`), per-frame dirty-rectangle cropping, and
/// optional lossy LZW phrase extension to maximize clarity per byte.
final class VideoGifEncoder {
  /// Encodes [packedRgbFrames] containing `frameDelaysCs.length` consecutive
  /// `width * height * 3` RGB24 frames into GIF89a bytes.
  ///
  /// - [maxColors]: opaque palette size (at most `255` when animated, leaving
  ///   one index for delta transparency).
  /// - [temporalThreshold]: L1 RGB distance (`|dR| + |dG| + |dB|`) below which
  ///   unchanged pixels reuse the previously displayed canvas pixel.
  /// - [ditherStrength]: scales Sierra-Lite error diffusion (`0.0` disables
  ///   dithering; `0.55–0.70` balances smooth gradients with LZW efficiency).
  /// - [lzwLossyTolerance]: when `> 0`, allows the LZW encoder to extend an
  ///   existing dictionary phrase with a visually near palette neighbor within
  ///   this L1 RGB tolerance, trading imperceptible color drift for 15–35%
  ///   smaller output (freeing byte budget for higher resolution).
  static EncodedGif encode({
    required Uint8List packedRgbFrames,
    required int width,
    required int height,
    required List<int> frameDelaysCs,
    int maxColors = 255,
    int temporalThreshold = 8,
    bool enableDithering = true,
    double ditherStrength = 0.65,
    int lzwLossyTolerance = 0,
  }) {
    final frameCount = frameDelaysCs.length;
    final bytesPerFrame = width * height * 3;
    if (width <= 0 ||
        height <= 0 ||
        frameCount == 0 ||
        packedRgbFrames.length < frameCount * bytesPerFrame) {
      throw ArgumentError('Invalid RGB frame buffer or dimensions.');
    }

    final clampedColors = maxColors.clamp(2, frameCount > 1 ? 255 : 256);
    final effectiveDitherStrength = enableDithering
        ? ditherStrength.clamp(0.0, 1.0)
        : 0.0;
    final useTransparency = frameCount > 1;

    // Partition into scenes when hard cuts occur so different scenes never
    // starve each other of palette slots.
    final sceneStarts = _detectSceneStarts(
      packedRgbFrames: packedRgbFrames,
      frameCount: frameCount,
      bytesPerFrame: bytesPerFrame,
    );
    final sceneCount = sceneStarts.length;
    final scenePalettes = List<_ScenePalette>.generate(sceneCount, (s) {
      final startFrame = sceneStarts[s];
      final endFrame = s + 1 < sceneCount ? sceneStarts[s + 1] : frameCount;
      final palette = WuQuantizer.quantizeMotionWeighted(
        packedRgbFrames: packedRgbFrames,
        bytesPerFrame: bytesPerFrame,
        startFrame: startFrame,
        endFrame: endFrame,
        maxColors: clampedColors,
      );
      final requiredEntries = palette.length + (useTransparency ? 1 : 0);
      final bits = _ceilLog2(math.max(4, requiredEntries)).clamp(2, 8);
      final tableSize = 1 << bits;
      final neighbors = lzwLossyTolerance > 0
          ? palette.buildCloseNeighbors(maxL1Distance: lzwLossyTolerance)
          : null;
      return _ScenePalette(
        palette: palette,
        tableBits: bits,
        tableSize: tableSize,
        transparentIndex: tableSize - 1,
        minCodeSize: math.max(2, bits),
        closeNeighbors: neighbors,
      );
    });

    final globalScene = scenePalettes.first;
    final out = BytesBuilder(copy: false)
      // GIF89a header.
      ..add(const [0x47, 0x49, 0x46, 0x38, 0x39, 0x61]);

    // Logical screen descriptor.
    _writeUint16(out, width);
    _writeUint16(out, height);
    out
      ..addByte(0x80 | 0x70 | (globalScene.tableBits - 1))
      ..addByte(0) // Background color index.
      ..addByte(0) // Pixel aspect ratio.
      // Global color table (scene 0).
      ..add(_buildColorTableBytes(globalScene.palette, globalScene.tableSize));

    // NETSCAPE2.0 infinite loop application extension.
    if (frameCount > 1) {
      out.add(const [
        0x21,
        0xFF,
        0x0B,
        0x4E,
        0x45,
        0x54,
        0x53,
        0x43,
        0x41,
        0x50,
        0x45,
        0x32,
        0x2E,
        0x30,
        0x03,
        0x01,
        0x00,
        0x00,
        0x00,
      ]);
    }

    final pixelCount = width * height;
    final canvasR = Uint8List(pixelCount);
    final canvasG = Uint8List(pixelCount);
    final canvasB = Uint8List(pixelCount);
    final indexed = Uint8List(pixelCount);
    final curErrR = Int16List(width + 2);
    final curErrG = Int16List(width + 2);
    final curErrB = Int16List(width + 2);
    final nextErrR = Int16List(width + 2);
    final nextErrG = Int16List(width + 2);
    final nextErrB = Int16List(width + 2);
    final lzw = _LzwEncoder();
    final maxChannelDiff = math.max(4, (temporalThreshold * 2) ~/ 3);
    final ditherScaleFixed = (effectiveDitherStrength * 256).round();

    _PendingFrame? pending;
    var emittedFrames = 0;

    void flushPending() {
      final frame = pending;
      if (frame == null) return;
      _writeFrame(out: out, lzw: lzw, frame: frame);
      emittedFrames++;
      pending = null;
    }

    var sceneIndex = 0;
    for (var frameIndex = 0; frameIndex < frameCount; frameIndex++) {
      while (sceneIndex + 1 < sceneCount &&
          frameIndex >= sceneStarts[sceneIndex + 1]) {
        sceneIndex++;
      }
      final activeScene = scenePalettes[sceneIndex];
      final palette = activeScene.palette;
      final isSceneStart = frameIndex == sceneStarts[sceneIndex];
      final useLocalColorTable = sceneIndex > 0;
      final delayCs = math.max(2, frameDelaysCs[frameIndex]);
      final frameOffset = frameIndex * bytesPerFrame;
      final transparentIndex = activeScene.transparentIndex;

      var minX = width;
      var minY = height;
      var maxX = -1;
      var maxY = -1;

      curErrR.fillRange(0, curErrR.length, 0);
      curErrG.fillRange(0, curErrG.length, 0);
      curErrB.fillRange(0, curErrB.length, 0);

      for (var y = 0; y < height; y++) {
        nextErrR.fillRange(0, nextErrR.length, 0);
        nextErrG.fillRange(0, nextErrG.length, 0);
        nextErrB.fillRange(0, nextErrB.length, 0);

        final leftToRight = y.isEven;
        final xStart = leftToRight ? 0 : width - 1;
        final xEnd = leftToRight ? width : -1;
        final xStep = leftToRight ? 1 : -1;
        final rowStart = y * width;

        for (var x = xStart; x != xEnd; x += xStep) {
          final p = rowStart + x;
          final rgbOffset = frameOffset + p * 3;
          final srcR = packedRgbFrames[rgbOffset];
          final srcG = packedRgbFrames[rgbOffset + 1];
          final srcB = packedRgbFrames[rgbOffset + 2];

          if (!isSceneStart && useTransparency) {
            final dr = (srcR - canvasR[p]).abs();
            final dg = (srcG - canvasG[p]).abs();
            final db = (srcB - canvasB[p]).abs();
            final l1 = dr + dg + db;
            final maxC = math.max(dr, math.max(dg, db));
            if (l1 <= temporalThreshold && maxC <= maxChannelDiff) {
              indexed[p] = transparentIndex;
              continue;
            }
          }

          final errIdx = x + 1;
          final targetR = ditherScaleFixed > 0
              ? (srcR + curErrR[errIdx]).clamp(0, 255)
              : srcR;
          final targetG = ditherScaleFixed > 0
              ? (srcG + curErrG[errIdx]).clamp(0, 255)
              : srcG;
          final targetB = ditherScaleFixed > 0
              ? (srcB + curErrB[errIdx]).clamp(0, 255)
              : srcB;

          final palIdx = palette.findNearest(targetR, targetG, targetB);
          final palR = palette.reds[palIdx];
          final palG = palette.greens[palIdx];
          final palB = palette.blues[palIdx];

          indexed[p] = palIdx;
          canvasR[p] = palR;
          canvasG[p] = palG;
          canvasB[p] = palB;

          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;

          if (ditherScaleFixed > 0) {
            final rawER = targetR - palR;
            final rawEG = targetG - palG;
            final rawEB = targetB - palB;
            // Suppress tiny 1-bit chatter in flat regions to boost LZW runs.
            if (rawER.abs() + rawEG.abs() + rawEB.abs() > 8) {
              final eR = ((rawER * ditherScaleFixed) >> 8).clamp(-28, 28);
              final eG = ((rawEG * ditherScaleFixed) >> 8).clamp(-28, 28);
              final eB = ((rawEB * ditherScaleFixed) >> 8).clamp(-28, 28);

              final nextX = errIdx + xStep;
              curErrR[nextX] += eR >> 1;
              curErrG[nextX] += eG >> 1;
              curErrB[nextX] += eB >> 1;

              nextErrR[errIdx] += eR >> 2;
              nextErrG[errIdx] += eG >> 2;
              nextErrB[errIdx] += eB >> 2;

              final diagX = errIdx - xStep;
              nextErrR[diagX] += eR >> 2;
              nextErrG[diagX] += eG >> 2;
              nextErrB[diagX] += eB >> 2;
            }
          }
        }

        curErrR.setAll(0, nextErrR);
        curErrG.setAll(0, nextErrG);
        curErrB.setAll(0, nextErrB);
      }

      if (isSceneStart) {
        flushPending();
        pending = _PendingFrame(
          left: 0,
          top: 0,
          width: width,
          height: height,
          pixels: Uint8List.fromList(indexed),
          delayCs: delayCs,
          hasTransparency: false,
          scene: activeScene,
          useLocalColorTable: useLocalColorTable,
        );
        continue;
      }

      if (maxX < minX || maxY < minY) {
        // Frame is visually identical to the previous canvas; extend delay.
        pending!.delayCs += delayCs;
        continue;
      }

      flushPending();
      final cropW = maxX - minX + 1;
      final cropH = maxY - minY + 1;
      final cropped = Uint8List(cropW * cropH);
      for (var row = 0; row < cropH; row++) {
        final srcStart = (minY + row) * width + minX;
        cropped.setRange(row * cropW, (row + 1) * cropW, indexed, srcStart);
      }
      pending = _PendingFrame(
        left: minX,
        top: minY,
        width: cropW,
        height: cropH,
        pixels: cropped,
        delayCs: delayCs,
        hasTransparency: true,
        scene: activeScene,
        useLocalColorTable: useLocalColorTable,
      );
    }

    flushPending();
    out.addByte(0x3B); // GIF trailer.

    return EncodedGif(
      bytes: out.takeBytes(),
      width: width,
      height: height,
      frameCount: emittedFrames,
    );
  }

  /// Detects hard scene cuts where both pixel content (`>= 65%` changed) AND
  /// coarse `4 x 4 x 4` RGB color distribution shift significantly between
  /// consecutive frames, avoiding false cuts during fast camera pans.
  static List<int> _detectSceneStarts({
    required Uint8List packedRgbFrames,
    required int frameCount,
    required int bytesPerFrame,
  }) {
    if (frameCount <= 2) return const [0];
    final pixelsPerFrame = bytesPerFrame ~/ 3;
    final sampleStride = math.max(1, pixelsPerFrame ~/ 2048);
    final starts = <int>[0];
    final prevHist = Int32List(64);
    final curHist = Int32List(64);
    var lastCut = 0;

    for (var f = 1; f < frameCount; f++) {
      // Avoid creating tiny 1-frame scenes during brief flashes.
      if (f - lastCut < 3) continue;
      final curOffset = f * bytesPerFrame;
      final prevOffset = (f - 1) * bytesPerFrame;
      var sampled = 0;
      var changed = 0;
      prevHist.fillRange(0, 64, 0);
      curHist.fillRange(0, 64, 0);

      for (var p = 0; p < pixelsPerFrame; p += sampleStride) {
        final o = curOffset + p * 3;
        final po = prevOffset + p * 3;
        final cr = packedRgbFrames[o];
        final cg = packedRgbFrames[o + 1];
        final cb = packedRgbFrames[o + 2];
        final pr = packedRgbFrames[po];
        final pg = packedRgbFrames[po + 1];
        final pb = packedRgbFrames[po + 2];

        final diff = (cr - pr).abs() + (cg - pg).abs() + (cb - pb).abs();
        sampled++;
        if (diff >= 54) changed++;

        curHist[((cr >> 6) << 4) | ((cg >> 6) << 2) | (cb >> 6)]++;
        prevHist[((pr >> 6) << 4) | ((pg >> 6) << 2) | (pb >> 6)]++;
      }

      if (sampled > 0 && changed / sampled >= 0.65) {
        var histDiff = 0;
        for (var bin = 0; bin < 64; bin++) {
          histDiff += (curHist[bin] - prevHist[bin]).abs();
        }
        // Normalized L1 histogram distance is in [0, 2]; >= 0.60 indicates a
        // genuine palette/scene shift rather than camera motion in one scene.
        if (histDiff / sampled >= 0.60) {
          starts.add(f);
          lastCut = f;
          // Cap scene count to avoid excessive local palette work on strobes.
          if (starts.length >= 5) break;
        }
      }
    }
    return starts;
  }

  static Uint8List _buildColorTableBytes(
    QuantizedPalette palette,
    int tableSize,
  ) {
    final bytes = Uint8List(tableSize * 3);
    for (var i = 0; i < palette.length; i++) {
      bytes[i * 3] = palette.reds[i];
      bytes[i * 3 + 1] = palette.greens[i];
      bytes[i * 3 + 2] = palette.blues[i];
    }
    return bytes;
  }

  static void _writeFrame({
    required BytesBuilder out,
    required _LzwEncoder lzw,
    required _PendingFrame frame,
  }) {
    final scene = frame.scene;
    // Graphic Control Extension.
    // Disposal = 1 (do not dispose -> bits 4..2 = 001 = 0x04).
    final packedGce = frame.hasTransparency ? 0x05 : 0x04;
    out
      ..add(const [0x21, 0xF9, 0x04])
      ..addByte(packedGce);
    _writeUint16(out, frame.delayCs.clamp(2, 65535));
    out
      ..addByte(frame.hasTransparency ? scene.transparentIndex : 0)
      ..addByte(0x00)
      // Image Descriptor.
      ..addByte(0x2C);
    _writeUint16(out, frame.left);
    _writeUint16(out, frame.top);
    _writeUint16(out, frame.width);
    _writeUint16(out, frame.height);

    if (frame.useLocalColorTable) {
      out
        ..addByte(0x80 | (scene.tableBits - 1))
        ..add(_buildColorTableBytes(scene.palette, scene.tableSize));
    } else {
      out.addByte(0x00); // Use Global Color Table, non-interlaced.
    }

    // Table-based LZW image data.
    out.addByte(scene.minCodeSize);
    lzw.encode(
      pixels: frame.pixels,
      minCodeSize: scene.minCodeSize,
      out: out,
      transparentIndex: frame.hasTransparency ? scene.transparentIndex : -1,
      closeNeighbors: scene.closeNeighbors,
    );
    out.addByte(0x00); // Sub-block terminator.
  }

  static void _writeUint16(BytesBuilder out, int value) {
    out
      ..addByte(value & 0xFF)
      ..addByte((value >> 8) & 0xFF);
  }

  static int _ceilLog2(int value) {
    var bits = 0;
    var n = value - 1;
    while (n > 0) {
      bits++;
      n >>= 1;
    }
    return bits;
  }
}

/// Output of [VideoGifEncoder.encode].
final class EncodedGif {
  /// Creates an encoded GIF result.
  const new({
    required this.bytes,
    required this.width,
    required this.height,
    required this.frameCount,
  });

  /// Encoded GIF89a binary payload.
  final Uint8List bytes;

  /// Canvas width in pixels.
  final int width;

  /// Canvas height in pixels.
  final int height;

  /// Number of emitted animation frames.
  final int frameCount;
}

final class _ScenePalette {
  const new({
    required this.palette,
    required this.tableBits,
    required this.tableSize,
    required this.transparentIndex,
    required this.minCodeSize,
    required this.closeNeighbors,
  });

  final QuantizedPalette palette;
  final int tableBits;
  final int tableSize;
  final int transparentIndex;
  final int minCodeSize;
  final List<List<int>>? closeNeighbors;
}

final class _PendingFrame {
  new({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    required this.pixels,
    required this.delayCs,
    required this.hasTransparency,
    required this.scene,
    required this.useLocalColorTable,
  });

  final int left;
  final int top;
  final int width;
  final int height;
  final Uint8List pixels;
  int delayCs;
  final bool hasTransparency;
  final _ScenePalette scene;
  final bool useLocalColorTable;
}

/// GIF89a variable-width LSB-first LZW encoder with optional lossy dictionary
/// phrase extension.
final class _LzwEncoder {
  static const _hashSize = 5003;
  static const _maxTableSize = 4096;

  final Int32List _hashKeys = Int32List(_hashSize);
  final Int16List _hashCodes = Int16List(_hashSize);
  final Uint8List _subBlock = Uint8List(255);

  int _bitBuffer = 0;
  int _bitCount = 0;
  int _subBlockLength = 0;

  void encode({
    required Uint8List pixels,
    required int minCodeSize,
    required BytesBuilder out,
    int transparentIndex = -1,
    List<List<int>>? closeNeighbors,
  }) {
    if (pixels.isEmpty) return;

    final clearCode = 1 << minCodeSize;
    final eoiCode = clearCode + 1;

    _bitBuffer = 0;
    _bitCount = 0;
    _subBlockLength = 0;
    _clearTable();

    var codeSize = minCodeSize + 1;
    var nextCode = eoiCode + 1;
    var maxCodeForSize = 1 << codeSize;

    _emitCode(clearCode, codeSize, out);

    var prefix = pixels[0];
    final length = pixels.length;
    for (var i = 1; i < length; i++) {
      final k = pixels[i];
      final key = (prefix << 8) | k;
      final slot = _probe(key);
      if (_hashKeys[slot] == key) {
        prefix = _hashCodes[slot];
        continue;
      }

      // Lossy LZW phrase extension: if a visually near palette neighbor
      // continues an existing dictionary phrase, adopt it instead of breaking
      // the run. Transparency is always preserved verbatim.
      if (closeNeighbors != null &&
          k != transparentIndex &&
          k < closeNeighbors.length) {
        final neighbors = closeNeighbors[k];
        var extended = false;
        for (var n = 0; n < neighbors.length; n++) {
          final alt = neighbors[n];
          final altKey = (prefix << 8) | alt;
          final altSlot = _probe(altKey);
          if (_hashKeys[altSlot] == altKey) {
            prefix = _hashCodes[altSlot];
            extended = true;
            break;
          }
        }
        if (extended) continue;
      }

      _emitCode(prefix, codeSize, out);
      if (nextCode < _maxTableSize) {
        if (nextCode == maxCodeForSize && codeSize < 12) {
          codeSize++;
          maxCodeForSize = 1 << codeSize;
        }
        _hashKeys[slot] = key;
        _hashCodes[slot] = nextCode;
        nextCode++;
      } else {
        _emitCode(clearCode, codeSize, out);
        _clearTable();
        codeSize = minCodeSize + 1;
        nextCode = eoiCode + 1;
        maxCodeForSize = 1 << codeSize;
      }
      prefix = k;
    }

    _emitCode(prefix, codeSize, out);
    if (nextCode == maxCodeForSize && codeSize < 12) {
      codeSize++;
    }
    _emitCode(eoiCode, codeSize, out);
    _flushBits(out);
  }

  int _probe(int key) {
    final k = key & 0xFF;
    final prefix = key >> 8;
    var slot = ((k << 5) ^ prefix) % _hashSize;
    if (slot < 0) slot += _hashSize;
    final step = slot == 0 ? 1 : _hashSize - slot;
    while (_hashKeys[slot] != -1 && _hashKeys[slot] != key) {
      slot -= step;
      if (slot < 0) slot += _hashSize;
    }
    return slot;
  }

  void _clearTable() {
    _hashKeys.fillRange(0, _hashSize, -1);
  }

  void _emitCode(int code, int codeSize, BytesBuilder out) {
    _bitBuffer |= code << _bitCount;
    _bitCount += codeSize;
    while (_bitCount >= 8) {
      _subBlock[_subBlockLength++] = _bitBuffer & 0xFF;
      _bitBuffer >>= 8;
      _bitCount -= 8;
      if (_subBlockLength == 255) {
        out
          ..addByte(255)
          ..add(Uint8List.fromList(_subBlock));
        _subBlockLength = 0;
      }
    }
  }

  void _flushBits(BytesBuilder out) {
    if (_bitCount > 0) {
      _subBlock[_subBlockLength++] = _bitBuffer & 0xFF;
      _bitBuffer = 0;
      _bitCount = 0;
    }
    if (_subBlockLength > 0) {
      out
        ..addByte(_subBlockLength)
        ..add(_subBlock.sublist(0, _subBlockLength));
      _subBlockLength = 0;
    }
  }
}
