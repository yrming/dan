/// Selects a single local video through the platform gallery picker.
abstract interface class StatusVideoPicker {
  /// Returns the selected local video path, or `null` if the user cancels.
  Future<String?> pickVideo();
}

/// A sanitized platform or file-read failure during video selection.
final class StatusVideoPickFailure implements Exception {
  /// Creates a video selection failure.
  const new();
}
