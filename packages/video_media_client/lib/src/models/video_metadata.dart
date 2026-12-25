import 'package:equatable/equatable.dart';

/// Basic container metadata read from a local video file.
final class VideoMetadata extends Equatable {
  /// Creates video metadata.
  const VideoMetadata({
    required this.durationMs,
    required this.width,
    required this.height,
    this.frameRate,
  });

  /// Total duration in milliseconds.
  final int durationMs;

  /// Display width in pixels (after applying track rotation transform).
  final int width;

  /// Display height in pixels (after applying track rotation transform).
  final int height;

  /// Nominal frame rate in frames per second, when reported by the platform.
  final double? frameRate;

  @override
  List<Object?> get props => [durationMs, width, height, frameRate];
}
