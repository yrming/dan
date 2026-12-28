import 'dart:typed_data';
import 'dart:ui' show Rect;

/// Shares or saves status images through platform integrations.
abstract interface class StatusImageActionsService {
  /// Opens the system share sheet for the image at [imageUrl].
  Future<void> share(String imageUrl, {Rect? sharePositionOrigin});

  /// Saves the image at [imageUrl] into the device photo gallery.
  Future<void> saveToGallery(String imageUrl);

  /// Shares a generated PNG image through the system share sheet.
  Future<void> sharePng(Uint8List imageBytes, {Rect? sharePositionOrigin});

  /// Saves a generated PNG image into the device photo gallery.
  Future<void> savePngToGallery(Uint8List imageBytes);

  /// Removes any cached disk entry for [imageUrl] so subsequent loads retry.
  Future<void> evictCachedImage(String imageUrl);
}

/// Base type for sanitized status image action failures.
sealed class StatusImageActionFailure implements Exception {
  const new();
}

/// Thrown when the status image cannot be shared.
final class StatusImageShareFailure extends StatusImageActionFailure {
  /// Creates a sanitized share failure.
  const new();
}

/// Thrown when the status image cannot be saved to the gallery.
final class StatusImageGallerySaveFailure extends StatusImageActionFailure {
  /// Creates a sanitized gallery save failure.
  const new();
}
