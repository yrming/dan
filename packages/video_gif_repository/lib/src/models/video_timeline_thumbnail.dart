import 'dart:typed_data';

import 'package:equatable/equatable.dart';

/// A filmstrip thumbnail displayed on the video trim timeline.
final class VideoTimelineThumbnail extends Equatable {
  /// Creates an immutable timeline thumbnail.
  VideoTimelineThumbnail({required this.timestamp, required Uint8List bytes})
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView();

  /// Video position represented by this thumbnail.
  final Duration timestamp;

  /// Encoded thumbnail image bytes.
  final Uint8List bytes;

  @override
  List<Object> get props => [timestamp, bytes];
}
