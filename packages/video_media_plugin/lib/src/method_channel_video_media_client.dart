import 'package:flutter/services.dart';
import 'package:video_media_client/video_media_client.dart';

/// Platform-channel implementation of [VideoMediaClient] backed by native
/// AVFoundation (iOS/macOS) and MediaMetadataRetriever (Android).
class MethodChannelVideoMediaClient implements VideoMediaClient {
  /// Creates a platform-channel video media client.
  const MethodChannelVideoMediaClient({MethodChannel channel = defaultChannel})
    : this._(channel);

  const MethodChannelVideoMediaClient._(this._channel);

  /// Default platform channel name shared with native hosts.
  static const defaultChannel = MethodChannel('dev.yrm.dan/video_media');

  final MethodChannel _channel;

  @override
  Future<VideoMetadata> getMetadata(String videoPath) async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'getMetadata',
        {'path': videoPath},
      );
      if (result == null) {
        throw const VideoMediaMetadataFailure('Platform returned no metadata.');
      }
      final durationMs = (result['durationMs'] as num?)?.toInt();
      final width = (result['width'] as num?)?.toInt();
      final height = (result['height'] as num?)?.toInt();
      final frameRate = (result['frameRate'] as num?)?.toDouble();
      if (durationMs == null || width == null || height == null) {
        throw const VideoMediaMetadataFailure('Incomplete video metadata.');
      }
      return VideoMetadata(
        durationMs: durationMs,
        width: width,
        height: height,
        frameRate: frameRate,
      );
    } on VideoMediaException {
      rethrow;
    } on Object catch (error) {
      throw VideoMediaMetadataFailure(error.toString());
    }
  }

  @override
  Future<List<VideoThumbnail>> extractThumbnails({
    required String videoPath,
    required List<int> timestampsMs,
    required int maxHeight,
  }) async {
    try {
      final raw = await _channel.invokeListMethod<Object?>(
        'extractThumbnails',
        {
          'path': videoPath,
          'timestampsMs': timestampsMs,
          'maxHeight': maxHeight,
        },
      );
      if (raw == null) return const [];
      final thumbnails = <VideoThumbnail>[];
      for (final item in raw) {
        if (item is! Map<Object?, Object?>) continue;
        final timestampMs = (item['timestampMs'] as num?)?.toInt();
        final bytes = item['bytes'];
        if (timestampMs != null && bytes is Uint8List && bytes.isNotEmpty) {
          thumbnails.add(
            VideoThumbnail(timestampMs: timestampMs, bytes: bytes),
          );
        }
      }
      return thumbnails;
    } on VideoMediaException {
      rethrow;
    } on Object catch (error) {
      throw VideoMediaFrameExtractionFailure(error.toString());
    }
  }

  @override
  Future<ExtractedVideoFrames> extractRgbFrames({
    required String videoPath,
    required int startMs,
    required int endMs,
    required int fps,
    required int maxDimension,
  }) async {
    try {
      final result = await _channel
          .invokeMapMethod<String, Object?>('extractRgbFrames', {
            'path': videoPath,
            'startMs': startMs,
            'endMs': endMs,
            'fps': fps,
            'maxDimension': maxDimension,
          });
      if (result == null) {
        throw const VideoMediaFrameExtractionFailure(
          'Platform returned no extracted frames.',
        );
      }
      final width = (result['width'] as num?)?.toInt();
      final height = (result['height'] as num?)?.toInt();
      final framesFilePath = result['framesFilePath'] as String?;
      final rawTimestamps = result['timestampsMs'] as List<Object?>?;
      if (width == null ||
          height == null ||
          framesFilePath == null ||
          rawTimestamps == null) {
        throw const VideoMediaFrameExtractionFailure(
          'Incomplete extracted frames payload.',
        );
      }
      final timestampsMs = [
        for (final entry in rawTimestamps)
          if (entry is num) entry.toInt(),
      ];
      return ExtractedVideoFrames(
        width: width,
        height: height,
        timestampsMs: timestampsMs,
        framesFilePath: framesFilePath,
      );
    } on VideoMediaException {
      rethrow;
    } on Object catch (error) {
      throw VideoMediaFrameExtractionFailure(error.toString());
    }
  }
}
