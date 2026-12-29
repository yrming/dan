import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:video_gif_repository/src/exceptions/exceptions.dart';
import 'package:video_gif_repository/src/gif_encoder.dart';
import 'package:video_gif_repository/src/models/models.dart';
import 'package:video_media_client/video_media_client.dart';

/// Orchestrates local video inspection, filmstrip thumbnails, and adaptive
/// high-quality GIF generation within Fanfou's upload byte budget.
class VideoGifRepository {
  /// Creates a video-to-GIF repository.
  const new({
    required VideoMediaClient mediaClient,
    int maxGifBytes = defaultMaxGifBytes,
    Future<Directory> Function()? temporaryDirectoryProvider,
  }) : this._(mediaClient, maxGifBytes, temporaryDirectoryProvider);

  const new _(
    this._mediaClient,
    this.maxGifBytes,
    this._temporaryDirectoryProvider,
  ) : assert(maxGifBytes > 0, 'The GIF byte budget must be positive.');

  /// Fanfou's 3 MiB (3,145,728 bytes) animated GIF upload limit.
  static const defaultMaxGifBytes = 3145728;

  /// Maximum selectable video segment length.
  static const maxSegmentDuration = Duration(seconds: 5);

  /// Minimum selectable video segment length when the source video permits.
  static const minSegmentDuration = Duration(milliseconds: 500);

  /// Maximum encoded GIF byte size targeted by this repository.
  final int maxGifBytes;

  final VideoMediaClient _mediaClient;
  final Future<Directory> Function()? _temporaryDirectoryProvider;

  /// Reads video metadata and transforms it into a domain [VideoClipInfo].
  Future<VideoClipInfo> loadVideoInfo(String videoPath) async {
    try {
      final metadata = await _mediaClient.getMetadata(videoPath);
      if (metadata.durationMs <= 0 ||
          metadata.width <= 0 ||
          metadata.height <= 0) {
        throw const VideoGifLoadFailure('Video metadata is empty or invalid.');
      }
      return VideoClipInfo(
        path: videoPath,
        duration: Duration(milliseconds: metadata.durationMs),
        width: metadata.width,
        height: metadata.height,
        frameRate: metadata.frameRate,
      );
    } on VideoGifFailure {
      rethrow;
    } on VideoMediaException catch (error) {
      throw VideoGifLoadFailure(error.message);
    } on Object {
      throw const VideoGifLoadFailure('Unable to load video metadata.');
    }
  }

  /// Extracts evenly distributed thumbnails across [duration] for the trimmer
  /// filmstrip.
  Future<List<VideoTimelineThumbnail>> loadThumbnails({
    required String videoPath,
    required Duration duration,
    required int count,
    int maxHeight = 220,
  }) {
    if (count <= 0 || duration <= Duration.zero) {
      return Future.syncValue(const []);
    }
    final durationMs = duration.inMilliseconds;
    final timestamps = List<Duration>.generate(count, (index) {
      final position = ((index + 0.5) / count * durationMs).round();
      return Duration(
        milliseconds: position.clamp(0, math.max(0, durationMs - 1)),
      );
    });
    return loadThumbnailsAtTimestamps(
      videoPath: videoPath,
      timestamps: timestamps,
      maxHeight: maxHeight,
    );
  }

  /// Extracts thumbnails at specific [timestamps] so long timelines can load
  /// visible filmstrip tiles on demand at full display resolution.
  Future<List<VideoTimelineThumbnail>> loadThumbnailsAtTimestamps({
    required String videoPath,
    required List<Duration> timestamps,
    int maxHeight = 220,
  }) async {
    if (timestamps.isEmpty) return const [];
    final timestampsMs = [
      for (final ts in timestamps) math.max(0, ts.inMilliseconds),
    ];
    try {
      final thumbnails = await _mediaClient.extractThumbnails(
        videoPath: videoPath,
        timestampsMs: timestampsMs,
        maxHeight: maxHeight,
      );
      return [
        for (final thumbnail in thumbnails)
          VideoTimelineThumbnail(
            timestamp: Duration(milliseconds: thumbnail.timestampMs),
            bytes: thumbnail.bytes,
          ),
      ];
    } on VideoMediaException catch (error) {
      throw VideoGifLoadFailure(error.message);
    } on Object {
      throw const VideoGifLoadFailure('Unable to load video thumbnails.');
    }
  }

  /// Generates the highest-clarity animated GIF that fits within [maxBytes]
  /// (defaulting to [maxGifBytes], Fanfou's 3 MiB limit) for the selected
  /// `[start, end]` range of [videoInfo].
  Future<VideoGifResult> generateGif({
    required VideoClipInfo videoInfo,
    required Duration start,
    required Duration end,
    int? maxBytes,
    bool Function()? isCancelled,
  }) async {
    final byteBudget = maxBytes ?? maxGifBytes;
    if (byteBudget <= 0) {
      throw const VideoGifInvalidRangeFailure('Byte budget must be positive.');
    }

    if (videoInfo.width <= 0 || videoInfo.height <= 0) {
      throw const VideoGifInvalidRangeFailure(
        'Video dimensions must be positive.',
      );
    }

    final totalMs = videoInfo.duration.inMilliseconds;
    final startMs = start.inMilliseconds;
    final endMs = end.inMilliseconds;
    final selectedMs = endMs - startMs;
    final minMs = math.min(totalMs, minSegmentDuration.inMilliseconds);

    if (totalMs <= 0 ||
        startMs < 0 ||
        endMs > totalMs ||
        selectedMs < minMs ||
        selectedMs > maxSegmentDuration.inMilliseconds + 50) {
      throw const VideoGifInvalidRangeFailure(
        'Selected video range is outside allowed bounds.',
      );
    }

    final clampedEndMs = math.min(
      endMs,
      startMs + maxSegmentDuration.inMilliseconds,
    );
    final durationMs = clampedEndMs - startMs;
    final durationSec = durationMs / 1000.0;

    // Extract once at a generous sharpness ceiling (never upscaling source).
    final sourceMaxEdge = math.max(videoInfo.width, videoInfo.height);
    final ceilingMaxDimension = math.min(
      sourceMaxEdge,
      durationSec <= 2.5 ? 720 : 640,
    );
    final ceilingFps =
        videoInfo.frameRate != null &&
            videoInfo.frameRate!.isFinite &&
            videoInfo.frameRate! > 0
        ? videoInfo.frameRate!.round().clamp(6, 15)
        : 15;

    ExtractedVideoFrames extracted;
    try {
      extracted = await _mediaClient.extractRgbFrames(
        videoPath: videoInfo.path,
        startMs: startMs,
        endMs: clampedEndMs,
        fps: ceilingFps,
        maxDimension: math.max(32, ceilingMaxDimension),
      );
    } on VideoMediaException catch (error) {
      throw VideoGifEncodeFailure(error.message);
    } on Object {
      throw const VideoGifEncodeFailure('Unable to extract video frames.');
    }

    if (extracted.frameCount == 0 ||
        extracted.width <= 0 ||
        extracted.height <= 0) {
      await _deleteFileQuietly(extracted.framesFilePath);
      throw const VideoGifEncodeFailure('No video frames were extracted.');
    }

    try {
      if (isCancelled?.call() ?? false) {
        throw const VideoGifEncodeFailure('GIF export was cancelled.');
      }
      final encoded = await Isolate.run(
        () => _encodeAdaptively(
          framesFilePath: extracted.framesFilePath,
          width: extracted.width,
          height: extracted.height,
          timestampsMs: extracted.timestampsMs,
          startMs: startMs,
          endMs: clampedEndMs,
          ceilingFps: ceilingFps,
          maxBytes: byteBudget,
        ),
      );
      if (isCancelled?.call() ?? false) {
        throw const VideoGifEncodeFailure('GIF export was cancelled.');
      }

      final outputDir = _temporaryDirectoryProvider != null
          ? await _temporaryDirectoryProvider()
          : Directory('${Directory.systemTemp.path}/dan-video-gif');
      if (!outputDir.existsSync()) {
        await outputDir.create(recursive: true);
      }
      await _pruneStaleGifFiles(outputDir);
      final timestamp = DateTime.now().microsecondsSinceEpoch;
      final nonce = math.Random().nextInt(1 << 32);
      final tempFile = File('${outputDir.path}/video_${timestamp}_$nonce.tmp');
      final outputFile = File(
        '${outputDir.path}/video_${timestamp}_$nonce.gif',
      );
      try {
        await tempFile.writeAsBytes(encoded.bytes, flush: true);
        await tempFile.rename(outputFile.path);
      } on Object {
        await _deleteFileQuietly(tempFile.path);
        rethrow;
      }

      return VideoGifResult(
        filePath: outputFile.path,
        bytes: encoded.bytes,
        width: encoded.width,
        height: encoded.height,
        frameCount: encoded.frameCount,
        duration: Duration(milliseconds: durationMs),
      );
    } on VideoGifFailure {
      rethrow;
    } on VideoMediaException catch (error) {
      throw VideoGifEncodeFailure(error.message);
    } on Object {
      throw const VideoGifEncodeFailure('Unable to encode animated GIF.');
    } finally {
      await _deleteFileQuietly(extracted.framesFilePath);
    }
  }
}

Future<void> _deleteFileQuietly(String path) async {
  try {
    final file = File(path);
    if (file.existsSync()) {
      await file.delete();
    }
  } on FileSystemException {
    // Best-effort temporary file cleanup.
  }
}

/// Keeps at most the latest 3 temporary GIF files generated by this repository
/// in [directory] and cleans up orphaned `.tmp` files from interrupted writes.
Future<void> _pruneStaleGifFiles(Directory directory) async {
  try {
    final now = DateTime.now();
    final entries = <({File file, DateTime modified})>[];
    await for (final entity in directory.list()) {
      if (entity is! File) continue;
      final name = entity.path.split(RegExp(r'[/\\]')).last;
      if (!name.startsWith('video_')) continue;
      if (name.endsWith('.tmp')) {
        try {
          final modified = entity.statSync().modified;
          if (now.difference(modified) > const Duration(minutes: 5)) {
            await _deleteFileQuietly(entity.path);
          }
        } on FileSystemException {
          // File may have been deleted concurrently.
        }
        continue;
      }
      if (!name.endsWith('.gif')) continue;
      try {
        final stat = entity.statSync();
        entries.add((file: entity, modified: stat.modified));
      } on FileSystemException {
        // File may have been deleted concurrently.
      }
    }
    if (entries.length <= 3) return;
    entries.sort((a, b) => b.modified.compareTo(a.modified));
    for (final stale in entries.skip(3)) {
      await _deleteFileQuietly(stale.file.path);
    }
  } on FileSystemException {
    // Best-effort cache pruning.
  }
}

/// Runs inside a background isolate to find the highest-clarity GIF encoding
/// that fits tightly within [maxBytes].
EncodedGif _encodeAdaptively({
  required String framesFilePath,
  required int width,
  required int height,
  required List<int> timestampsMs,
  required int startMs,
  required int endMs,
  required int ceilingFps,
  required int maxBytes,
}) {
  final raf = File(framesFilePath).openSync();
  try {
    final frameCount = timestampsMs.length;
    final srcBytesPerFrame = width * height * 3;
    final expectedBytes = frameCount * srcBytesPerFrame;
    if (raf.lengthSync() < expectedBytes) {
      throw const VideoGifEncodeFailure('Extracted frame buffer is truncated.');
    }
    final frameScratch = Uint8List(srcBytesPerFrame);

    EncodedGif encodeCandidate({
      required int targetWidth,
      required int targetHeight,
      required int targetFps,
      required int maxColors,
      required int temporalThreshold,
      required double ditherStrength,
      required int lzwLossyTolerance,
    }) {
      final selectedIndices = _decimateFrameIndices(
        frameCount: frameCount,
        sourceFps: ceilingFps,
        targetFps: targetFps,
      );
      final selectedTimestamps = [
        for (final index in selectedIndices) timestampsMs[index],
      ];
      final delays = _computeDelaysCs(
        timestampsMs: selectedTimestamps,
        startMs: startMs,
        endMs: endMs,
      );
      final frames = _extractAndResizeFramesLanczos(
        framesFile: raf,
        frameScratch: frameScratch,
        srcWidth: width,
        srcHeight: height,
        dstWidth: targetWidth,
        dstHeight: targetHeight,
        frameIndices: selectedIndices,
      );
      return VideoGifEncoder.encode(
        packedRgbFrames: frames,
        width: targetWidth,
        height: targetHeight,
        frameDelaysCs: delays,
        maxColors: maxColors,
        temporalThreshold: temporalThreshold,
        ditherStrength: ditherStrength,
        lzwLossyTolerance: lzwLossyTolerance,
      );
    }

    // Attempt 1: Full extracted resolution, full ceiling FPS, lossless LZW.
    var latest = encodeCandidate(
      targetWidth: width,
      targetHeight: height,
      targetFps: ceilingFps,
      maxColors: 255,
      temporalThreshold: 6,
      ditherStrength: 0.65,
      lzwLossyTolerance: 0,
    );
    if (latest.bytes.length <= maxBytes) return latest;

    // Clarity-first strategy: drop 15 fps -> 12 fps before shrinking
    // resolution, freeing ~20% byte budget while keeping full pixel sharpness.
    var activeFps = ceilingFps > 12 ? 12 : ceilingFps;
    if (activeFps < ceilingFps) {
      latest = encodeCandidate(
        targetWidth: width,
        targetHeight: height,
        targetFps: activeFps,
        maxColors: 255,
        temporalThreshold: 8,
        ditherStrength: 0.60,
        lzwLossyTolerance: 0,
      );
      if (latest.bytes.length <= maxBytes) return latest;
    }

    // Attempt 3: Preserve FULL resolution & activeFps via gentle Lossy LZW and
    // slightly calmer dithering when within ~1.40x of the budget.
    if (latest.bytes.length <= (maxBytes * 1.40).round()) {
      latest = encodeCandidate(
        targetWidth: width,
        targetHeight: height,
        targetFps: activeFps,
        maxColors: 255,
        temporalThreshold: 12,
        ditherStrength: 0.45,
        lzwLossyTolerance: 14,
      );
      if (latest.bytes.length <= maxBytes) return latest;
    }

    // Adaptive longest-edge resolution search with upper-bound binary
    // refinement so portrait, landscape, and ultra-wide clips scale
    // symmetrically right below the 3 MiB ceiling.
    final sourceLongest = math.max(width, height);
    var currentLongest = sourceLongest;
    var failedLongest = sourceLongest;
    var currentColors = 255;
    var currentThreshold = 12;
    var currentLossy = 14;
    var currentDither = 0.45;
    var currentBytes = latest.bytes.length;

    EncodedGif? bestPassing;
    var bestPassingLongest = 0;

    for (var attempt = 0; attempt < 8; attempt++) {
      final ratio = maxBytes / currentBytes;
      final areaScale = math.sqrt(ratio * 0.94).clamp(0.55, 0.93);

      final minLongest = math.min(64, sourceLongest);
      var nextLongest = _evenDimension(
        (currentLongest * areaScale).round(),
        minimum: minLongest,
        maximum: sourceLongest,
      );
      if (nextLongest == currentLongest) {
        nextLongest = _evenDimension(
          (currentLongest * 0.85).round(),
          minimum: minLongest,
          maximum: sourceLongest,
        );
      }
      final (nextWidth, nextHeight) = _scaledDimensionsForLongestEdge(
        longestEdge: nextLongest,
        srcWidth: width,
        srcHeight: height,
      );

      if (nextLongest <= 380 && activeFps > 10) {
        activeFps = 10;
      } else if (nextLongest <= 280 && activeFps > 8) {
        activeFps = 8;
      } else if (attempt >= 5 && activeFps > 6) {
        activeFps = 6;
      }

      if (attempt >= 4 && currentColors > 191) {
        currentColors = 191;
      } else if (attempt >= 6 && currentColors > 127) {
        currentColors = 127;
      } else if (attempt >= 7 && currentColors > 63) {
        currentColors = 63;
      }

      currentThreshold = math.min(24, currentThreshold + 2);
      currentLossy = math.min(22, currentLossy + 2);
      currentDither = math.max(0.30, currentDither - 0.05);

      final candidate = encodeCandidate(
        targetWidth: nextWidth,
        targetHeight: nextHeight,
        targetFps: activeFps,
        maxColors: currentColors,
        temporalThreshold: currentThreshold,
        ditherStrength: currentDither,
        lzwLossyTolerance: currentLossy,
      );

      if (candidate.bytes.length <= maxBytes) {
        bestPassing = candidate;
        bestPassingLongest = nextLongest;
        break;
      }

      failedLongest = nextLongest;
      currentLongest = nextLongest;
      currentBytes = candidate.bytes.length;
    }

    if (bestPassing == null) {
      throw const VideoGifSizeLimitExceededFailure(
        'Unable to encode GIF within the allowed upload size.',
      );
    }

    // Binary-search refinement upward when downscaling left >14% unused budget
    // and meaningful resolution headroom remains.
    var lowEdge = bestPassingLongest;
    var highEdge = failedLongest;
    for (var refine = 0; refine < 2; refine++) {
      if (bestPassing!.bytes.length >= (maxBytes * 0.86).round()) break;
      if (highEdge - lowEdge < 24) break;

      final midEdge = _evenDimension(
        (lowEdge + highEdge) ~/ 2,
        minimum: lowEdge + 2,
        maximum: highEdge - 2,
      );
      if (midEdge <= lowEdge || midEdge >= highEdge) break;
      final (midW, midH) = _scaledDimensionsForLongestEdge(
        longestEdge: midEdge,
        srcWidth: width,
        srcHeight: height,
      );

      final probe = encodeCandidate(
        targetWidth: midW,
        targetHeight: midH,
        targetFps: activeFps,
        maxColors: currentColors,
        temporalThreshold: currentThreshold,
        ditherStrength: currentDither,
        lzwLossyTolerance: currentLossy,
      );
      if (probe.bytes.length <= maxBytes) {
        bestPassing = probe;
        lowEdge = midEdge;
      } else {
        highEdge = midEdge;
      }
    }

    return bestPassing!;
  } finally {
    raf.closeSync();
  }
}

int _evenDimension(int value, {required int minimum, required int maximum}) {
  final effectiveMin = math.min(minimum, maximum);
  final clamped = value.clamp(effectiveMin, maximum);
  if (clamped <= 2) return clamped;
  final even = clamped.isEven ? clamped : clamped - 1;
  return even < effectiveMin ? clamped : even;
}

(int, int) _scaledDimensionsForLongestEdge({
  required int longestEdge,
  required int srcWidth,
  required int srcHeight,
}) {
  final srcLongest = math.max(srcWidth, srcHeight);
  final scale = longestEdge / srcLongest;
  final dstW = _evenDimension(
    (srcWidth * scale).round(),
    minimum: 2,
    maximum: srcWidth,
  );
  final dstH = _evenDimension(
    (srcHeight * scale).round(),
    minimum: 2,
    maximum: srcHeight,
  );
  return (dstW, dstH);
}

/// Computes cumulative centisecond frame delays so total playback duration
/// matches `[startMs, endMs]` without rounding drift.
List<int> _computeDelaysCs({
  required List<int> timestampsMs,
  required int startMs,
  required int endMs,
}) {
  final count = timestampsMs.length;
  if (count == 0) return const [];
  final totalDurationMs = math.max(20, endMs - startMs);
  if (count == 1) {
    return [math.max(2, (totalDurationMs / 10).round())];
  }

  final delays = List<int>.filled(count, 2);
  var emittedCs = 0;
  for (var i = 0; i < count; i++) {
    final nextTimestampMs = i + 1 < count ? timestampsMs[i + 1] : endMs;
    final relativeNextMs = (nextTimestampMs - startMs).clamp(
      0,
      totalDurationMs,
    );
    final targetCs = (relativeNextMs / 10).round();
    final delay = math.max(2, targetCs - emittedCs);
    delays[i] = delay;
    emittedCs += delay;
  }
  return delays;
}

List<int> _decimateFrameIndices({
  required int frameCount,
  required int sourceFps,
  required int targetFps,
}) {
  if (frameCount <= 1 || targetFps >= sourceFps) {
    return List<int>.generate(frameCount, (i) => i);
  }
  final targetCount = math.max(1, (frameCount * targetFps / sourceFps).round());
  if (targetCount >= frameCount) {
    return List<int>.generate(frameCount, (i) => i);
  }
  return List<int>.generate(targetCount, (i) {
    final mapped = (i * (frameCount - 1) / math.max(1, targetCount - 1))
        .round();
    return mapped.clamp(0, frameCount - 1);
  });
}

/// 2-pass separable Lanczos-2 downscaler streaming RGB24 frames one at a time
/// from [framesFile] into a single reusable [frameScratch] buffer to keep
/// isolate peak RAM low.
Uint8List _extractAndResizeFramesLanczos({
  required RandomAccessFile framesFile,
  required Uint8List frameScratch,
  required int srcWidth,
  required int srcHeight,
  required int dstWidth,
  required int dstHeight,
  required List<int> frameIndices,
}) {
  final srcBytesPerFrame = srcWidth * srcHeight * 3;
  final dstBytesPerFrame = dstWidth * dstHeight * 3;
  final output = Uint8List(frameIndices.length * dstBytesPerFrame);

  void readFrameIntoScratch(int frameIndex) {
    framesFile.setPositionSync(frameIndex * srcBytesPerFrame);
    var offset = 0;
    while (offset < srcBytesPerFrame) {
      final read = framesFile.readIntoSync(
        frameScratch,
        offset,
        srcBytesPerFrame,
      );
      if (read <= 0) {
        throw const VideoGifEncodeFailure(
          'Extracted frame buffer is truncated.',
        );
      }
      offset += read;
    }
  }

  if (srcWidth == dstWidth && srcHeight == dstHeight) {
    for (var i = 0; i < frameIndices.length; i++) {
      readFrameIntoScratch(frameIndices[i]);
      output.setRange(
        i * dstBytesPerFrame,
        (i + 1) * dstBytesPerFrame,
        frameScratch,
      );
    }
    return output;
  }

  final xTaps = _buildLanczos2Taps(srcSize: srcWidth, dstSize: dstWidth);
  final yTaps = _buildLanczos2Taps(srcSize: srcHeight, dstSize: dstHeight);
  final intermediate = Uint8List(dstWidth * srcHeight * 3);

  for (var f = 0; f < frameIndices.length; f++) {
    readFrameIntoScratch(frameIndices[f]);
    final dstFrameOffset = f * dstBytesPerFrame;

    // Pass 1: Horizontal Lanczos-2 resample (srcWidth -> dstWidth).
    for (var y = 0; y < srcHeight; y++) {
      final srcRowOffset = y * srcWidth * 3;
      final midRowOffset = y * dstWidth * 3;
      for (var dx = 0; dx < dstWidth; dx++) {
        final tap = xTaps[dx];
        final start = tap.start;
        final weights = tap.weights;
        var sumR = 0.0;
        var sumG = 0.0;
        var sumB = 0.0;
        for (var k = 0; k < weights.length; k++) {
          final w = weights[k];
          final idx = srcRowOffset + (start + k) * 3;
          sumR += frameScratch[idx] * w;
          sumG += frameScratch[idx + 1] * w;
          sumB += frameScratch[idx + 2] * w;
        }
        final midIdx = midRowOffset + dx * 3;
        intermediate[midIdx] = sumR.round().clamp(0, 255);
        intermediate[midIdx + 1] = sumG.round().clamp(0, 255);
        intermediate[midIdx + 2] = sumB.round().clamp(0, 255);
      }
    }

    // Pass 2: Vertical Lanczos-2 resample (srcHeight -> dstHeight).
    for (var dy = 0; dy < dstHeight; dy++) {
      final tap = yTaps[dy];
      final start = tap.start;
      final weights = tap.weights;
      final dstRowOffset = dstFrameOffset + dy * dstWidth * 3;
      for (var dx = 0; dx < dstWidth; dx++) {
        var sumR = 0.0;
        var sumG = 0.0;
        var sumB = 0.0;
        for (var k = 0; k < weights.length; k++) {
          final w = weights[k];
          final idx = ((start + k) * dstWidth + dx) * 3;
          sumR += intermediate[idx] * w;
          sumG += intermediate[idx + 1] * w;
          sumB += intermediate[idx + 2] * w;
        }
        final dstIdx = dstRowOffset + dx * 3;
        output[dstIdx] = sumR.round().clamp(0, 255);
        output[dstIdx + 1] = sumG.round().clamp(0, 255);
        output[dstIdx + 2] = sumB.round().clamp(0, 255);
      }
    }
  }
  return output;
}

final class _LanczosTap {
  const new({required this.start, required this.weights});

  final int start;
  final Float64List weights;
}

List<_LanczosTap> _buildLanczos2Taps({
  required int srcSize,
  required int dstSize,
}) {
  const radius = 2.0;
  final scale = srcSize / dstSize;
  final filterScale = scale > 1.0 ? scale : 1.0;
  final support = radius * filterScale;

  return List<_LanczosTap>.generate(dstSize, (dst) {
    final center = (dst + 0.5) * scale - 0.5;
    final left = math.max(0, (center - support).ceil());
    final right = math.min(srcSize - 1, (center + support).floor());
    final count = math.max(1, right - left + 1);
    final weights = Float64List(count);
    var sum = 0.0;

    for (var i = 0; i < count; i++) {
      final x = (left + i - center) / filterScale;
      final w = _lanczos2(x);
      weights[i] = w;
      sum += w;
    }

    if (sum != 0) {
      final inv = 1.0 / sum;
      for (var i = 0; i < count; i++) {
        weights[i] *= inv;
      }
    } else {
      weights[0] = 1.0;
    }
    return _LanczosTap(start: left, weights: weights);
  });
}

double _lanczos2(double x) {
  final ax = x.abs();
  if (ax < 1e-6) return 1;
  if (ax >= 2.0) return 0;
  final pix = math.pi * ax;
  final pixHalf = pix * 0.5;
  return (math.sin(pix) / pix) * (math.sin(pixHalf) / pixHalf);
}
