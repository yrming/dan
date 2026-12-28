import 'package:equatable/equatable.dart';

/// Photo URLs attached to a Fanfou status.
///
/// Fanfou exposes multiple sizes for a status photo. The repository keeps all
/// of them so presentation can choose the best URL for each context without
/// depending on the external API field names.
final class StatusPhotoUrls extends Equatable {
  /// Creates status photo URLs.
  const StatusPhotoUrls({
    this.thumbnailUrl,
    this.imageUrl,
    this.largeUrl,
    this.originUrl,
  }) : assert(
         thumbnailUrl != null ||
             imageUrl != null ||
             largeUrl != null ||
             originUrl != null,
         'At least one photo URL must be provided.',
       );

  /// Thumbnail URL, usually best for compact list previews.
  final String? thumbnailUrl;

  /// Regular image URL, usually best for compact album grids.
  final String? imageUrl;

  /// Large resized image URL, usually best for timeline feed display.
  final String? largeUrl;

  /// Original full-resolution image URL, usually best for full-screen viewing
  /// and saving or sharing.
  final String? originUrl;

  /// Thumbnail-size URL (`thumburl`), falling back to larger sizes.
  String get thumbnail =>
      _requireUrl(thumbnailUrl ?? imageUrl ?? largeUrl ?? originUrl);

  /// Standard-size URL (`imageurl`), falling back to other sizes.
  String get image =>
      _requireUrl(imageUrl ?? largeUrl ?? originUrl ?? thumbnailUrl);

  /// Large-size URL (`largeurl`), falling back to other sizes.
  String get large =>
      _requireUrl(largeUrl ?? originUrl ?? imageUrl ?? thumbnailUrl);

  /// Original full-resolution URL (`originurl`), falling back to smaller sizes.
  String get origin =>
      _requireUrl(originUrl ?? largeUrl ?? imageUrl ?? thumbnailUrl);

  /// Distinct photo URLs ordered from highest to lowest resolution
  /// (`origin` -> `large` -> `image` -> `thumbnail`).
  List<String> get fallbackChain {
    final urls = <String>[];
    for (final url in [originUrl, largeUrl, imageUrl, thumbnailUrl]) {
      final trimmed = url?.trim();
      if (trimmed != null && trimmed.isNotEmpty && !urls.contains(trimmed)) {
        urls.add(trimmed);
      }
    }
    return List.unmodifiable(urls);
  }

  @override
  List<Object?> get props => [thumbnailUrl, imageUrl, largeUrl, originUrl];
}

String _requireUrl(String? url) {
  if (url == null) {
    throw StateError('At least one photo URL must be provided.');
  }
  return url;
}
