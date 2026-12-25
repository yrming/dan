import 'dart:typed_data';

import 'package:equatable/equatable.dart';

/// A locally selected photo and its preview bytes.
final class StatusComposerPhoto extends Equatable {
  /// Copies [bytes] so the selected photo remains immutable.
  new({required this.path, required Uint8List bytes})
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView();

  /// Local file passed to the upload endpoint.
  final String path;

  /// Bytes used to render the preview without widget-level file access.
  final Uint8List bytes;

  /// Whether this attachment is a GIF image.
  bool get isGif =>
      path.toLowerCase().endsWith('.gif') ||
      (bytes.length >= 6 &&
          bytes[0] == 0x47 &&
          bytes[1] == 0x49 &&
          bytes[2] == 0x46 &&
          bytes[3] == 0x38 &&
          (bytes[4] == 0x37 || bytes[4] == 0x39) &&
          bytes[5] == 0x61);

  @override
  List<Object> get props => [path, bytes];
}
