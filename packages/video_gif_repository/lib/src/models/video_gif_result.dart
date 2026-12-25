import 'dart:typed_data';

import 'package:equatable/equatable.dart';

/// A generated animated GIF file ready to attach to a status draft.
final class VideoGifResult extends Equatable {
  /// Creates an immutable GIF result.
  VideoGifResult({
    required this.filePath,
    required Uint8List bytes,
    required this.width,
    required this.height,
    required this.frameCount,
    required this.duration,
  }) : bytes = Uint8List.fromList(bytes).asUnmodifiableView();

  /// Local `.gif` file path.
  final String filePath;

  /// Encoded GIF89a bytes.
  final Uint8List bytes;

  /// Encoded pixel width.
  final int width;

  /// Encoded pixel height.
  final int height;

  /// Number of emitted animation frames.
  final int frameCount;

  /// Total animation duration.
  final Duration duration;

  @override
  List<Object> get props => [
    filePath,
    bytes,
    width,
    height,
    frameCount,
    duration,
  ];
}
