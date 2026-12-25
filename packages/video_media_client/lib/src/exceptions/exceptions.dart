/// Base exception thrown by video media extraction operations.
sealed class VideoMediaException implements Exception {
  /// Creates a video media exception.
  const VideoMediaException([this.message]);

  /// Optional diagnostic message.
  final String? message;
}

/// Thrown when video metadata cannot be read or is invalid.
final class VideoMediaMetadataFailure extends VideoMediaException {
  /// Creates a metadata failure.
  const VideoMediaMetadataFailure([super.message]);
}

/// Thrown when thumbnails or video frames cannot be extracted.
final class VideoMediaFrameExtractionFailure extends VideoMediaException {
  /// Creates a frame extraction failure.
  const VideoMediaFrameExtractionFailure([super.message]);
}
