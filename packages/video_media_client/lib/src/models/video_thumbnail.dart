import 'dart:typed_data';

import 'package:equatable/equatable.dart';

/// An encoded thumbnail image extracted at a specific video timestamp.
final class VideoThumbnail extends Equatable {
  /// Creates an immutable thumbnail.
  VideoThumbnail({required this.timestampMs, required Uint8List bytes})
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView();

  /// Video timestamp in milliseconds.
  final int timestampMs;

  /// Encoded image bytes (JPEG/PNG) suitable for UI preview.
  final Uint8List bytes;

  @override
  List<Object> get props => [timestampMs, bytes];
}
