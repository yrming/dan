import 'package:equatable/equatable.dart';

/// Domain metadata describing a local video selected for GIF trimming.
final class VideoClipInfo extends Equatable {
  /// Creates video clip information.
  const VideoClipInfo({
    required this.path,
    required this.duration,
    required this.width,
    required this.height,
    this.frameRate,
  });

  /// Local filesystem path of the source video.
  final String path;

  /// Total playback duration.
  final Duration duration;

  /// Display width in pixels.
  final int width;

  /// Display height in pixels.
  final int height;

  /// Nominal frame rate when available.
  final double? frameRate;

  /// Display aspect ratio (`width / height`), falling back to `16 / 9`.
  double get aspectRatio => width > 0 && height > 0 ? width / height : 16 / 9;

  @override
  List<Object?> get props => [path, duration, width, height, frameRate];
}
