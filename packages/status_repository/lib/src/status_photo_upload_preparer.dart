import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as image;
import 'package:status_repository/src/exceptions/exceptions.dart';
import 'package:status_repository/src/status_photo_format.dart';

/// Prepares an upload without changing the original photo.
class StatusPhotoUploadPreparer {
  /// Uses Fanfou's 4 MiB photo limit and 3 MiB GIF limit by default.
  const StatusPhotoUploadPreparer({
    this.maxBytes = 4194304,
    this.maxGifBytes = 3145728,
    this.maxInputBytes = 52428800,
  }) : assert(maxBytes > 0, 'The upload limit must be positive.'),
       assert(maxGifBytes > 0, 'The GIF upload limit must be positive.'),
       assert(maxInputBytes > 0, 'The input byte limit must be positive.');

  /// Maximum number of bytes sent to the photo endpoint.
  final int maxBytes;

  /// Maximum encoded GIF size, in bytes.
  final int maxGifBytes;

  /// Maximum raw input file size allowed before decoding into memory.
  final int maxInputBytes;

  /// Strips EXIF/GPS and other privacy metadata from JPEG and PNG uploads and
  /// compresses oversized files off the main isolate.
  Future<PreparedStatusPhoto> prepare(File source) async {
    Directory? temporaryDirectory;
    try {
      final length = await source.length();
      if (length == 0 || length > maxInputBytes) {
        throw const StatusRepositoryPhotoPreparationFailure();
      }
      final handle = await source.open();
      final StatusPhotoFormat format;
      try {
        format = StatusPhotoFormat.detect(source.path, await handle.read(12));
      } finally {
        await handle.close();
      }
      final limit = format == StatusPhotoFormat.gif ? maxGifBytes : maxBytes;
      if (length <= limit) {
        if (format == StatusPhotoFormat.gif) {
          return PreparedStatusPhoto(file: source);
        }
        final path = source.path;
        final stripped = await Isolate.run(
          () => _stripSmallPhotoMetadata(path, limit, format),
        );
        if (stripped == null) {
          return PreparedStatusPhoto(file: source);
        }
        temporaryDirectory = await Directory.systemTemp.createTemp(
          'dan-status-photo-',
        );
        final file = File(
          '${temporaryDirectory.path}/upload.${stripped.extension}',
        );
        await file.writeAsBytes(stripped.bytes, flush: true);
        return PreparedStatusPhoto(
          file: file,
          temporaryDirectory: temporaryDirectory,
        );
      }

      final path = source.path;
      final bytes = await Isolate.run(() => _compress(path, limit, format));
      temporaryDirectory = await Directory.systemTemp.createTemp(
        'dan-status-photo-',
      );
      final extension = format == StatusPhotoFormat.gif ? 'gif' : 'jpg';
      final file = File('${temporaryDirectory.path}/upload.$extension');
      await file.writeAsBytes(bytes, flush: true);
      return PreparedStatusPhoto(
        file: file,
        temporaryDirectory: temporaryDirectory,
      );
    } on StatusRepositoryPhotoFormatFailure {
      rethrow;
    } on Object {
      if (temporaryDirectory != null) {
        await _removeTemporaryDirectory(temporaryDirectory);
      }
      throw const StatusRepositoryPhotoPreparationFailure();
    }
  }
}

/// An upload file and the temporary resources it owns, if any.
class PreparedStatusPhoto {
  /// Creates a prepared photo. Original files do not own temporary resources.
  const PreparedStatusPhoto({required this.file, this.temporaryDirectory});

  /// File ready to upload.
  final File file;

  /// Directory owned by this upload, never the original photo directory.
  final Directory? temporaryDirectory;

  /// Removes only the temporary upload copy.
  Future<void> dispose() async {
    if (temporaryDirectory case final directory?) {
      await _removeTemporaryDirectory(directory);
    }
  }
}

Future<void> _removeTemporaryDirectory(Directory directory) async {
  try {
    await directory.delete(recursive: true);
  } on FileSystemException {
    // Cache cleanup must not turn a successful upload into a failed submission.
  }
}

/// Strips EXIF, GPS, XMP, IPTC, and comment metadata from a small JPEG or PNG.
///
/// Returns `null` when the file already contains no metadata segments/chunks
/// so the caller can upload the original file directly without copying it.
Future<({Uint8List bytes, String extension})?> _stripSmallPhotoMetadata(
  String path,
  int maxBytes,
  StatusPhotoFormat format,
) async {
  final bytes = await File(path).readAsBytes();
  return switch (format) {
    StatusPhotoFormat.jpeg => switch (_stripJpegMetadata(
      bytes,
      maxBytes: maxBytes,
    )) {
      final stripped? => (bytes: stripped, extension: 'jpg'),
      null => null,
    },
    StatusPhotoFormat.png => _stripPngMetadata(bytes, maxBytes: maxBytes),
    StatusPhotoFormat.gif => null,
  };
}

/// Strips privacy metadata segments from [bytes].
///
/// If the JPEG carries a non-default EXIF orientation (`!= 1`), orientation is
/// baked into the pixels and re-encoded without metadata so stripping EXIF
/// never uploads a sideways photo. Otherwise metadata segments are stripped
/// losslessly from the bitstream.
Uint8List? _stripJpegMetadata(Uint8List bytes, {required int maxBytes}) {
  if (bytes.length < 4 || bytes[0] != 0xff || bytes[1] != 0xd8) {
    throw const StatusRepositoryPhotoPreparationFailure();
  }

  final exif = image.decodeJpgExif(bytes);
  final orientation = exif?.imageIfd.orientation;
  if (orientation != null && orientation != 1) {
    return _reencodeCleanJpeg(bytes, maxBytes: maxBytes);
  }

  final output = BytesBuilder(copy: false)..add(const [0xff, 0xd8]);
  var offset = 2;
  var strippedAny = false;

  while (offset < bytes.length) {
    if (bytes[offset] != 0xff) {
      // Malformed structure before SOS; fall back to clean re-encode so
      // metadata cannot slip through.
      return _reencodeCleanJpeg(bytes, maxBytes: maxBytes);
    }
    while (offset < bytes.length && bytes[offset] == 0xff) {
      offset++;
    }
    if (offset >= bytes.length) break;

    final marker = bytes[offset++];
    if (marker == 0xd9) {
      // EOI
      output.add(const [0xff, 0xd9]);
      break;
    }
    if (marker == 0xda) {
      // SOS: copy Start of Scan through the remainder of the bitstream.
      output
        ..add([0xff, marker])
        ..add(Uint8List.sublistView(bytes, offset));
      break;
    }
    if (marker == 0x01 || (marker >= 0xd0 && marker <= 0xd8)) {
      // Standalone marker without length.
      output.add([0xff, marker]);
      continue;
    }

    if (offset + 2 > bytes.length) {
      return _reencodeCleanJpeg(bytes, maxBytes: maxBytes);
    }
    final segmentLength = (bytes[offset] << 8) | bytes[offset + 1];
    if (segmentLength < 2 || offset + segmentLength > bytes.length) {
      return _reencodeCleanJpeg(bytes, maxBytes: maxBytes);
    }

    final segmentEnd = offset + segmentLength;
    if (_shouldStripJpegSegment(marker, bytes, offset + 2, segmentEnd)) {
      strippedAny = true;
    } else {
      output
        ..add([0xff, marker])
        ..add(Uint8List.sublistView(bytes, offset, segmentEnd));
    }
    offset = segmentEnd;
  }

  return strippedAny ? output.takeBytes() : null;
}

bool _shouldStripJpegSegment(
  int marker,
  Uint8List bytes,
  int payloadStart,
  int payloadEnd,
) {
  // APP1 (EXIF/GPS/XMP), APP3..APP13 (IPTC/Photoshop/Meta), APP15, COM.
  if (marker == 0xe1 ||
      (marker >= 0xe3 && marker <= 0xed) ||
      marker == 0xef ||
      marker == 0xfe) {
    return true;
  }
  // Keep ICC color profiles in APP2; strip other APP2 extensions (e.g. MPF).
  if (marker == 0xe2) {
    const iccPrefix = [
      0x49, 0x43, 0x43, 0x5f, 0x50, 0x52, // ICC_PR
      0x4f, 0x46, 0x49, 0x4c, 0x45, 0x00, // OFILE\0
    ];
    if (payloadEnd - payloadStart < iccPrefix.length) return true;
    for (var i = 0; i < iccPrefix.length; i++) {
      if (bytes[payloadStart + i] != iccPrefix[i]) return true;
    }
    return false;
  }
  return false;
}

/// Losslessly strips EXIF, text, XMP, and timestamp chunks from a PNG.
///
/// Falls back to clean pixel re-encoding if chunk framing is malformed or
/// truncated so metadata is never leaked and broken bitstreams are not
/// uploaded.
({Uint8List bytes, String extension})? _stripPngMetadata(
  Uint8List bytes, {
  required int maxBytes,
}) {
  const signatureLength = 8;
  if (bytes.length < signatureLength) {
    throw const StatusRepositoryPhotoPreparationFailure();
  }

  final output = BytesBuilder(copy: false)
    ..add(Uint8List.sublistView(bytes, 0, signatureLength));
  var offset = signatureLength;
  var strippedAny = false;
  var sawIend = false;
  var malformed = false;

  while (offset + 12 <= bytes.length) {
    final chunkLength =
        (bytes[offset] << 24) |
        (bytes[offset + 1] << 16) |
        (bytes[offset + 2] << 8) |
        bytes[offset + 3];
    final totalChunkBytes = 12 + chunkLength;
    if (chunkLength < 0 || offset + totalChunkBytes > bytes.length) {
      malformed = true;
      break;
    }
    final type = String.fromCharCodes(bytes, offset + 4, offset + 8);
    if (_pngMetadataChunkTypes.contains(type)) {
      strippedAny = true;
    } else {
      output.add(
        Uint8List.sublistView(bytes, offset, offset + totalChunkBytes),
      );
    }
    offset += totalChunkBytes;
    if (type == 'IEND') {
      sawIend = true;
      break;
    }
  }

  if (malformed || !sawIend) {
    return _reencodeCleanPng(bytes, maxBytes: maxBytes);
  }

  return strippedAny ? (bytes: output.takeBytes(), extension: 'png') : null;
}

({Uint8List bytes, String extension}) _reencodeCleanPng(
  Uint8List bytes, {
  required int maxBytes,
}) {
  final decoded = image.decodePng(bytes);
  if (decoded == null) throw const StatusRepositoryPhotoPreparationFailure();
  // Strip any decoded metadata fields before re-encoding.
  decoded
    ..textData = null
    ..exif = image.ExifData();
  final clean = Uint8List.fromList(image.encodePng(decoded));
  if (clean.length <= maxBytes) return (bytes: clean, extension: 'png');
  return (
    bytes: _encodeCleanJpegFromImage(decoded, maxBytes: maxBytes),
    extension: 'jpg',
  );
}

const _pngMetadataChunkTypes = <String>{'eXIf', 'tEXt', 'zTXt', 'iTXt', 'tIME'};

Uint8List _reencodeCleanJpeg(Uint8List bytes, {required int maxBytes}) {
  final decoded = image.decodeImage(bytes);
  if (decoded == null) throw const StatusRepositoryPhotoPreparationFailure();
  return _encodeCleanJpegFromImage(decoded, maxBytes: maxBytes);
}

Future<Uint8List> _compress(
  String path,
  int maxBytes,
  StatusPhotoFormat format,
) async {
  final decoded = image.decodeImage(await File(path).readAsBytes());
  if (decoded == null) throw const StatusRepositoryPhotoPreparationFailure();
  if (format == StatusPhotoFormat.gif) {
    var animation = decoded;
    while (true) {
      final bytes = image.encodeGif(animation);
      if (bytes.length <= maxBytes) return bytes;
      if (animation.width == 1 && animation.height == 1) {
        throw const StatusRepositoryPhotoPreparationFailure();
      }
      animation = _shrink(animation);
    }
  }
  return _encodeCleanJpegFromImage(decoded, maxBytes: maxBytes);
}

Uint8List _encodeCleanJpegFromImage(
  image.Image decoded, {
  required int maxBytes,
}) {
  final oriented = image.bakeOrientation(decoded);
  // Flatten transparency onto white and omit metadata from the upload copy.
  var photo = image.Image(width: oriented.width, height: oriented.height);
  image.fill(photo, color: image.ColorRgb8(255, 255, 255));
  image.compositeImage(photo, oriented);

  while (true) {
    for (final quality in [90, 80, 70, 60]) {
      final bytes = image.encodeJpg(photo, quality: quality);
      if (bytes.length <= maxBytes) return bytes;
    }
    if (photo.width == 1 && photo.height == 1) {
      throw const StatusRepositoryPhotoPreparationFailure();
    }
    photo = _shrink(photo);
  }
}

image.Image _shrink(image.Image photo) => image.copyResize(
  photo,
  width: math.max(1, (photo.width * 0.8).floor()),
  height: math.max(1, (photo.height * 0.8).floor()),
  interpolation: image.Interpolation.average,
);
