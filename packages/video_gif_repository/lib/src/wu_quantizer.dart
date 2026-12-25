import 'dart:math' as math;
import 'dart:typed_data';

/// A quantized RGB palette paired with a fast perceptual color matcher and
/// optional nearest-neighbor table for lossy LZW phrase matching.
final class QuantizedPalette {
  /// Creates a palette from parallel red, green, and blue channel tables.
  QuantizedPalette({
    required this.reds,
    required this.greens,
    required this.blues,
  }) : assert(
         reds.length == greens.length && greens.length == blues.length,
         'Palette channel arrays must share the same length.',
       ),
       _lut = Int16List(32768)..fillRange(0, 32768, -1);

  /// Red channel values (`0..255`).
  final Uint8List reds;

  /// Green channel values (`0..255`).
  final Uint8List greens;

  /// Blue channel values (`0..255`).
  final Uint8List blues;

  final Int16List _lut;

  /// Number of opaque palette colors.
  int get length => reds.length;

  /// Returns the closest palette index for RGB `(r, g, b)` using a cached
  /// 15-bit perceptual lookup table.
  int findNearest(int r, int g, int b) {
    final cr = r < 0 ? 0 : (r > 255 ? 255 : r);
    final cg = g < 0 ? 0 : (g > 255 ? 255 : g);
    final cb = b < 0 ? 0 : (b > 255 ? 255 : b);
    final r5 = cr >> 3;
    final g5 = cg >> 3;
    final b5 = cb >> 3;
    final key = (r5 << 10) | (g5 << 5) | b5;
    final cached = _lut[key];
    if (cached >= 0) return cached;

    final qr = (r5 << 3) | 4;
    final qg = (g5 << 3) | 4;
    final qb = (b5 << 3) | 4;
    final best = _findExactNearest(qr, qg, qb);
    _lut[key] = best;
    return best;
  }

  /// Precomputes up to [maxNeighbors] closest alternative palette indices for
  /// each palette color within L1 RGB distance [maxL1Distance].
  List<List<int>> buildCloseNeighbors({
    required int maxL1Distance,
    int maxNeighbors = 4,
  }) {
    final count = reds.length;
    if (maxL1Distance <= 0 || count <= 1) {
      return List<List<int>>.filled(count, const <int>[]);
    }
    final maxChannelDiff = math.max(4, (maxL1Distance * 2) ~/ 3);
    final result = List<List<int>>.generate(count, (i) {
      final ri = reds[i];
      final gi = greens[i];
      final bi = blues[i];
      final candidates = <({int index, int distance})>[];
      for (var j = 0; j < count; j++) {
        if (i == j) continue;
        final dr = (ri - reds[j]).abs();
        final dg = (gi - greens[j]).abs();
        final db = (bi - blues[j]).abs();
        final l1 = dr + dg + db;
        if (l1 <= maxL1Distance &&
            dr <= maxChannelDiff &&
            dg <= maxChannelDiff &&
            db <= maxChannelDiff) {
          final weighted = 2 * dr * dr + 4 * dg * dg + 3 * db * db;
          candidates.add((index: j, distance: weighted));
        }
      }
      if (candidates.isEmpty) return const <int>[];
      candidates.sort((a, b) => a.distance.compareTo(b.distance));
      final limit = math.min(maxNeighbors, candidates.length);
      return List<int>.generate(limit, (k) => candidates[k].index);
    });
    return result;
  }

  int _findExactNearest(int r, int g, int b) {
    var bestIndex = 0;
    var bestDistance = 0x7fffffff;
    final count = reds.length;
    for (var i = 0; i < count; i++) {
      final pr = reds[i];
      final pg = greens[i];
      final pb = blues[i];
      final dr = r - pr;
      final dg = g - pg;
      final db = b - pb;
      final rMean = (r + pr) >> 1;
      final distance =
          (((512 + rMean) * dr * dr) >> 8) +
          4 * dg * dg +
          (((767 - rMean) * db * db) >> 8);
      if (distance < bestDistance) {
        bestDistance = distance;
        bestIndex = i;
        if (distance == 0) break;
      }
    }
    return bestIndex;
  }
}

/// Xiaolin Wu's optimal variance-minimizing 3D color quantizer.
///
/// Supports both uniform sampling across a frame buffer and motion-weighted
/// sampling (`stats_mode=diff` style) that prioritizes changing foreground
/// subjects over static backgrounds.
final class WuQuantizer {
  /// Quantizes a packed sequence of RGB24 pixels into at most [maxColors]
  /// palette entries (`1 <= maxColors <= 256`).
  static QuantizedPalette quantize({
    required Uint8List packedRgbFrames,
    required int maxColors,
    int maxSamples = 1500000,
  }) {
    assert(
      maxColors >= 1 && maxColors <= 256,
      'maxColors must be between 1 and 256.',
    );
    final totalPixels = packedRgbFrames.length ~/ 3;
    if (totalPixels == 0) return _emptyPalette();

    final wt = Int64List(_tableSize);
    final mr = Int64List(_tableSize);
    final mg = Int64List(_tableSize);
    final mb = Int64List(_tableSize);
    final m2 = Float64List(_tableSize);

    final stride = math.max(1, (totalPixels / maxSamples).ceil());
    final byteStride = stride * 3;
    final byteLimit = totalPixels * 3;
    for (var offset = 0; offset < byteLimit; offset += byteStride) {
      final r = packedRgbFrames[offset];
      final g = packedRgbFrames[offset + 1];
      final b = packedRgbFrames[offset + 2];
      _accumulate(wt, mr, mg, mb, m2, r, g, b, 1);
    }

    return _finalizePalette(wt, mr, mg, mb, m2, maxColors);
  }

  /// Quantizes frames `[startFrame, endFrame)` from [packedRgbFrames] while
  /// giving higher weight to pixels that move between consecutive frames so
  /// foreground subjects receive richer palette allocation than static walls
  /// or skies.
  static QuantizedPalette quantizeMotionWeighted({
    required Uint8List packedRgbFrames,
    required int bytesPerFrame,
    required int startFrame,
    required int endFrame,
    required int maxColors,
    int motionWeight = 3,
    int motionThreshold = 14,
    int maxSamples = 1500000,
  }) {
    assert(
      maxColors >= 1 && maxColors <= 256,
      'maxColors must be between 1 and 256.',
    );
    final frameCount = endFrame - startFrame;
    final pixelsPerFrame = bytesPerFrame ~/ 3;
    if (frameCount <= 0 || pixelsPerFrame <= 0) return _emptyPalette();
    if (frameCount == 1) {
      final offset = startFrame * bytesPerFrame;
      return quantize(
        packedRgbFrames: Uint8List.sublistView(
          packedRgbFrames,
          offset,
          offset + bytesPerFrame,
        ),
        maxColors: maxColors,
        maxSamples: maxSamples,
      );
    }

    final wt = Int64List(_tableSize);
    final mr = Int64List(_tableSize);
    final mg = Int64List(_tableSize);
    final mb = Int64List(_tableSize);
    final m2 = Float64List(_tableSize);

    final totalPixels = frameCount * pixelsPerFrame;
    final stride = math.max(1, (totalPixels / maxSamples).ceil());

    // First frame contributes full base scene coverage with weight 1.
    final firstFrameOffset = startFrame * bytesPerFrame;
    for (var p = 0; p < pixelsPerFrame; p += stride) {
      final o = firstFrameOffset + p * 3;
      _accumulate(
        wt,
        mr,
        mg,
        mb,
        m2,
        packedRgbFrames[o],
        packedRgbFrames[o + 1],
        packedRgbFrames[o + 2],
        1,
      );
    }

    // Subsequent frames emphasize moving pixels so foreground subjects get
    // priority in the 255-color budget.
    for (var f = startFrame + 1; f < endFrame; f++) {
      final curOffset = f * bytesPerFrame;
      final prevOffset = (f - 1) * bytesPerFrame;
      for (var p = 0; p < pixelsPerFrame; p += stride) {
        final o = curOffset + p * 3;
        final po = prevOffset + p * 3;
        final r = packedRgbFrames[o];
        final g = packedRgbFrames[o + 1];
        final b = packedRgbFrames[o + 2];
        final diff =
            (r - packedRgbFrames[po]).abs() +
            (g - packedRgbFrames[po + 1]).abs() +
            (b - packedRgbFrames[po + 2]).abs();
        if (diff >= motionThreshold) {
          _accumulate(wt, mr, mg, mb, m2, r, g, b, motionWeight);
        }
      }
    }

    return _finalizePalette(wt, mr, mg, mb, m2, maxColors);
  }

  static QuantizedPalette _emptyPalette() => QuantizedPalette(
    reds: Uint8List.fromList([0]),
    greens: Uint8List.fromList([0]),
    blues: Uint8List.fromList([0]),
  );

  static void _accumulate(
    Int64List wt,
    Int64List mr,
    Int64List mg,
    Int64List mb,
    Float64List m2,
    int r,
    int g,
    int b,
    int weight,
  ) {
    final i = _index((r >> 3) + 1, (g >> 3) + 1, (b >> 3) + 1);
    wt[i] += weight;
    mr[i] += r * weight;
    mg[i] += g * weight;
    mb[i] += b * weight;
    m2[i] += (r * r + g * g + b * b) * weight;
  }

  static QuantizedPalette _finalizePalette(
    Int64List wt,
    Int64List mr,
    Int64List mg,
    Int64List mb,
    Float64List m2,
    int maxColors,
  ) {
    _buildMoments(wt, mr, mg, mb, m2);

    final boxes = List<_ColorBox>.generate(maxColors, (_) => _ColorBox());
    final variances = Float64List(maxColors);
    boxes[0]
      ..r0 = 0
      ..r1 = 32
      ..g0 = 0
      ..g1 = 32
      ..b0 = 0
      ..b1 = 32;

    var next = 0;
    var colorCount = maxColors;
    for (var i = 1; i < maxColors; i++) {
      if (_cut(boxes[next], boxes[i], wt, mr, mg, mb)) {
        variances[next] = boxes[next].volume > 1
            ? _variance(boxes[next], wt, mr, mg, mb, m2)
            : 0;
        variances[i] = boxes[i].volume > 1
            ? _variance(boxes[i], wt, mr, mg, mb, m2)
            : 0;
      } else {
        variances[next] = 0;
        i--;
      }

      next = 0;
      var bestVariance = variances[0];
      for (var k = 1; k <= i; k++) {
        if (variances[k] > bestVariance) {
          bestVariance = variances[k];
          next = k;
        }
      }
      if (bestVariance <= 0) {
        colorCount = i + 1;
        break;
      }
    }

    final reds = <int>[];
    final greens = <int>[];
    final blues = <int>[];
    for (var k = 0; k < colorCount; k++) {
      final weight = _vol(boxes[k], wt);
      if (weight <= 0) continue;
      reds.add((_vol(boxes[k], mr) / weight).round().clamp(0, 255));
      greens.add((_vol(boxes[k], mg) / weight).round().clamp(0, 255));
      blues.add((_vol(boxes[k], mb) / weight).round().clamp(0, 255));
    }

    if (reds.isEmpty) return _emptyPalette();

    return QuantizedPalette(
      reds: Uint8List.fromList(reds),
      greens: Uint8List.fromList(greens),
      blues: Uint8List.fromList(blues),
    );
  }

  static const _side = 33;
  static const int _tableSize = _side * _side * _side;
  static const _dirRed = 0;
  static const _dirGreen = 1;
  static const _dirBlue = 2;

  static int _index(int r, int g, int b) => (r * _side + g) * _side + b;

  static void _buildMoments(
    Int64List wt,
    Int64List mr,
    Int64List mg,
    Int64List mb,
    Float64List m2,
  ) {
    final area = Int64List(_side);
    final areaR = Int64List(_side);
    final areaG = Int64List(_side);
    final areaB = Int64List(_side);
    final area2 = Float64List(_side);

    for (var r = 1; r <= 32; r++) {
      area.fillRange(0, _side, 0);
      areaR.fillRange(0, _side, 0);
      areaG.fillRange(0, _side, 0);
      areaB.fillRange(0, _side, 0);
      area2.fillRange(0, _side, 0);
      for (var g = 1; g <= 32; g++) {
        var line = 0;
        var lineR = 0;
        var lineG = 0;
        var lineB = 0;
        var line2 = 0.0;
        for (var b = 1; b <= 32; b++) {
          final i = _index(r, g, b);
          line += wt[i];
          lineR += mr[i];
          lineG += mg[i];
          lineB += mb[i];
          line2 += m2[i];

          area[b] += line;
          areaR[b] += lineR;
          areaG[b] += lineG;
          areaB[b] += lineB;
          area2[b] += line2;

          final prev = _index(r - 1, g, b);
          wt[i] = wt[prev] + area[b];
          mr[i] = mr[prev] + areaR[b];
          mg[i] = mg[prev] + areaG[b];
          mb[i] = mb[prev] + areaB[b];
          m2[i] = m2[prev] + area2[b];
        }
      }
    }
  }

  static int _vol(_ColorBox box, Int64List m) {
    return m[_index(box.r1, box.g1, box.b1)] -
        m[_index(box.r1, box.g1, box.b0)] -
        m[_index(box.r1, box.g0, box.b1)] +
        m[_index(box.r1, box.g0, box.b0)] -
        m[_index(box.r0, box.g1, box.b1)] +
        m[_index(box.r0, box.g1, box.b0)] +
        m[_index(box.r0, box.g0, box.b1)] -
        m[_index(box.r0, box.g0, box.b0)];
  }

  static double _volDouble(_ColorBox box, Float64List m) {
    return m[_index(box.r1, box.g1, box.b1)] -
        m[_index(box.r1, box.g1, box.b0)] -
        m[_index(box.r1, box.g0, box.b1)] +
        m[_index(box.r1, box.g0, box.b0)] -
        m[_index(box.r0, box.g1, box.b1)] +
        m[_index(box.r0, box.g1, box.b0)] +
        m[_index(box.r0, box.g0, box.b1)] -
        m[_index(box.r0, box.g0, box.b0)];
  }

  static int _bottom(_ColorBox box, int dir, Int64List m) {
    return switch (dir) {
      _dirRed =>
        -m[_index(box.r0, box.g1, box.b1)] +
            m[_index(box.r0, box.g1, box.b0)] +
            m[_index(box.r0, box.g0, box.b1)] -
            m[_index(box.r0, box.g0, box.b0)],
      _dirGreen =>
        -m[_index(box.r1, box.g0, box.b1)] +
            m[_index(box.r1, box.g0, box.b0)] +
            m[_index(box.r0, box.g0, box.b1)] -
            m[_index(box.r0, box.g0, box.b0)],
      _ =>
        -m[_index(box.r1, box.g1, box.b0)] +
            m[_index(box.r1, box.g0, box.b0)] +
            m[_index(box.r0, box.g1, box.b0)] -
            m[_index(box.r0, box.g0, box.b0)],
    };
  }

  static int _top(_ColorBox box, int dir, int pos, Int64List m) {
    return switch (dir) {
      _dirRed =>
        m[_index(pos, box.g1, box.b1)] -
            m[_index(pos, box.g1, box.b0)] -
            m[_index(pos, box.g0, box.b1)] +
            m[_index(pos, box.g0, box.b0)],
      _dirGreen =>
        m[_index(box.r1, pos, box.b1)] -
            m[_index(box.r1, pos, box.b0)] -
            m[_index(box.r0, pos, box.b1)] +
            m[_index(box.r0, pos, box.b0)],
      _ =>
        m[_index(box.r1, box.g1, pos)] -
            m[_index(box.r1, box.g0, pos)] -
            m[_index(box.r0, box.g1, pos)] +
            m[_index(box.r0, box.g0, pos)],
    };
  }

  static double _variance(
    _ColorBox box,
    Int64List wt,
    Int64List mr,
    Int64List mg,
    Int64List mb,
    Float64List m2,
  ) {
    final weight = _vol(box, wt);
    if (weight <= 0) return 0;
    final dr = _vol(box, mr).toDouble();
    final dg = _vol(box, mg).toDouble();
    final db = _vol(box, mb).toDouble();
    final xx = _volDouble(box, m2);
    final result = xx - (dr * dr + dg * dg + db * db) / weight;
    return result > 0 ? result : 0;
  }

  static ({double maxValue, int cut}) _maximize(
    _ColorBox box,
    int dir,
    int first,
    int last,
    int wholeR,
    int wholeG,
    int wholeB,
    int wholeW,
    Int64List wt,
    Int64List mr,
    Int64List mg,
    Int64List mb,
  ) {
    final baseR = _bottom(box, dir, mr);
    final baseG = _bottom(box, dir, mg);
    final baseB = _bottom(box, dir, mb);
    final baseW = _bottom(box, dir, wt);

    var best = 0.0;
    var cut = -1;
    for (var i = first; i < last; i++) {
      final halfW = baseW + _top(box, dir, i, wt);
      if (halfW == 0) continue;
      final remW = wholeW - halfW;
      if (remW == 0) continue;

      final halfR = (baseR + _top(box, dir, i, mr)).toDouble();
      final halfG = (baseG + _top(box, dir, i, mg)).toDouble();
      final halfB = (baseB + _top(box, dir, i, mb)).toDouble();
      var score = (halfR * halfR + halfG * halfG + halfB * halfB) / halfW;

      final remR = wholeR - halfR;
      final remG = wholeG - halfG;
      final remB = wholeB - halfB;
      score += (remR * remR + remG * remG + remB * remB) / remW;

      if (score > best) {
        best = score;
        cut = i;
      }
    }
    return (maxValue: best, cut: cut);
  }

  static bool _cut(
    _ColorBox first,
    _ColorBox second,
    Int64List wt,
    Int64List mr,
    Int64List mg,
    Int64List mb,
  ) {
    final wholeR = _vol(first, mr);
    final wholeG = _vol(first, mg);
    final wholeB = _vol(first, mb);
    final wholeW = _vol(first, wt);

    final maxR = _maximize(
      first,
      _dirRed,
      first.r0 + 1,
      first.r1,
      wholeR,
      wholeG,
      wholeB,
      wholeW,
      wt,
      mr,
      mg,
      mb,
    );
    final maxG = _maximize(
      first,
      _dirGreen,
      first.g0 + 1,
      first.g1,
      wholeR,
      wholeG,
      wholeB,
      wholeW,
      wt,
      mr,
      mg,
      mb,
    );
    final maxB = _maximize(
      first,
      _dirBlue,
      first.b0 + 1,
      first.b1,
      wholeR,
      wholeG,
      wholeB,
      wholeW,
      wt,
      mr,
      mg,
      mb,
    );

    final int dir;
    if (maxR.maxValue >= maxG.maxValue && maxR.maxValue >= maxB.maxValue) {
      if (maxR.cut < 0) return false;
      dir = _dirRed;
    } else if (maxG.maxValue >= maxR.maxValue &&
        maxG.maxValue >= maxB.maxValue) {
      if (maxG.cut < 0) return false;
      dir = _dirGreen;
    } else {
      if (maxB.cut < 0) return false;
      dir = _dirBlue;
    }

    second
      ..r1 = first.r1
      ..g1 = first.g1
      ..b1 = first.b1;

    switch (dir) {
      case _dirRed:
        second
          ..r0 = first.r1 = maxR.cut
          ..g0 = first.g0
          ..b0 = first.b0;
      case _dirGreen:
        second
          ..g0 = first.g1 = maxG.cut
          ..r0 = first.r0
          ..b0 = first.b0;
      default:
        second
          ..b0 = first.b1 = maxB.cut
          ..r0 = first.r0
          ..g0 = first.g0;
    }

    return true;
  }
}

final class _ColorBox {
  int r0 = 0;
  int r1 = 0;
  int g0 = 0;
  int g1 = 0;
  int b0 = 0;
  int b1 = 0;

  int get volume => (r1 - r0) * (g1 - g0) * (b1 - b0);
}
