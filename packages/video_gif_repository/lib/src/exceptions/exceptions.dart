/// Base failure thrown by video-to-GIF operations.
sealed class VideoGifFailure implements Exception {
  /// Creates a video-to-GIF failure.
  const VideoGifFailure([this.message]);

  /// Optional diagnostic message.
  final String? message;
}

/// Thrown when video metadata or thumbnails cannot be loaded.
final class VideoGifLoadFailure extends VideoGifFailure {
  /// Creates a video load failure.
  const VideoGifLoadFailure([super.message]);
}

/// Thrown when the selected trim range is outside valid bounds.
final class VideoGifInvalidRangeFailure extends VideoGifFailure {
  /// Creates an invalid trim range failure.
  const VideoGifInvalidRangeFailure([super.message]);
}

/// Thrown when frame extraction or GIF encoding fails.
final class VideoGifEncodeFailure extends VideoGifFailure {
  /// Creates a GIF encoding failure.
  const VideoGifEncodeFailure([super.message]);
}

/// Thrown when the clip cannot be compressed within the byte budget.
final class VideoGifSizeLimitExceededFailure extends VideoGifFailure {
  /// Creates a size-limit failure.
  const VideoGifSizeLimitExceededFailure([super.message]);
}
