import 'package:video_media_client/src/models/models.dart';

/// Platform boundary for inspecting local videos and decoding frames.
abstract interface class VideoMediaClient {
  /// Reads container duration, display dimensions, and optional frame rate.
  Future<VideoMetadata> getMetadata(String videoPath);

  /// Extracts encoded thumbnails at the requested [timestampsMs].
  Future<List<VideoThumbnail>> extractThumbnails({
    required String videoPath,
    required List<int> timestampsMs,
    required int maxHeight,
  });

  /// Extracts packed RGB24 frames between [startMs] and [endMs] at [fps],
  /// scaled so the longest edge does not exceed [maxDimension].
  Future<ExtractedVideoFrames> extractRgbFrames({
    required String videoPath,
    required int startMs,
    required int endMs,
    required int fps,
    required int maxDimension,
  });
}
