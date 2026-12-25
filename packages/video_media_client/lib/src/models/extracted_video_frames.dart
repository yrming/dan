import 'package:equatable/equatable.dart';

/// A sequence of packed RGB24 video frames stored sequentially on disk.
///
/// Each frame occupies exactly `width * height * 3` bytes in row-major
/// `(R, G, B)` order. Storing the sequence in a temporary file keeps peak
/// native and platform-channel memory usage small.
final class ExtractedVideoFrames extends Equatable {
  /// Creates an extracted frame sequence descriptor.
  ExtractedVideoFrames({
    required this.width,
    required this.height,
    required List<int> timestampsMs,
    required this.framesFilePath,
  }) : timestampsMs = List<int>.unmodifiable(timestampsMs);

  /// Width of every extracted frame in pixels.
  final int width;

  /// Height of every extracted frame in pixels.
  final int height;

  /// Timestamp of each extracted frame in milliseconds.
  final List<int> timestampsMs;

  /// Path to the temporary packed RGB24 file owned by the caller.
  final String framesFilePath;

  /// Number of frames stored in [framesFilePath].
  int get frameCount => timestampsMs.length;

  /// Byte length of a single packed RGB24 frame.
  int get bytesPerFrame => width * height * 3;

  @override
  List<Object> get props => [width, height, timestampsMs, framesFilePath];
}
