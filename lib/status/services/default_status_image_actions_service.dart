import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:dan/status/services/status_image_actions_service.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:gal/gal.dart';
import 'package:share_plus/share_plus.dart';

/// Default [StatusImageActionsService] backed by the system share sheet and
/// the device photo gallery.
///
/// Images are resolved through [CacheManager], so an image already loaded by
/// the viewer is shared or saved without being downloaded again.
class DefaultStatusImageActionsService implements StatusImageActionsService {
  /// Creates a status image actions service.
  ///
  /// Pass a custom [cacheManager] in tests; defaults to
  /// [DefaultCacheManager], which is also what the viewer's image provider
  /// uses.
  new({
    CacheManager? cacheManager,
    Future<ShareResult> Function(ShareParams)? shareImage,
  }) : _cacheManager = cacheManager ?? DefaultCacheManager(),
       _shareImage = shareImage ?? SharePlus.instance.share;

  final CacheManager _cacheManager;
  final Future<ShareResult> Function(ShareParams) _shareImage;

  @override
  Future<void> share(String imageUrl, {Rect? sharePositionOrigin}) async {
    try {
      final file = await _cacheManager.getSingleFile(imageUrl);
      await _shareImage(
        ShareParams(
          files: [XFile(file.path)],
          sharePositionOrigin: sharePositionOrigin,
        ),
      );
    } on Object {
      throw const StatusImageShareFailure();
    }
  }

  @override
  Future<void> saveToGallery(String imageUrl) async {
    try {
      final file = await _cacheManager.getSingleFile(imageUrl);
      if (!await Gal.hasPermission()) {
        final granted = await Gal.requestPermission();
        if (!granted) throw const StatusImageGallerySaveFailure();
      }
      await Gal.putImage(file.path);
    } on StatusImageActionFailure {
      rethrow;
    } on Object {
      throw const StatusImageGallerySaveFailure();
    }
  }

  @override
  Future<void> sharePng(
    Uint8List imageBytes, {
    Rect? sharePositionOrigin,
  }) async {
    try {
      if (imageBytes.isEmpty) throw const FormatException('Empty PNG data.');
      await _shareImage(
        ShareParams(
          files: [XFile.fromData(imageBytes, mimeType: 'image/png')],
          fileNameOverrides: ['status.png'],
          sharePositionOrigin: sharePositionOrigin,
        ),
      );
    } on Object {
      throw const StatusImageShareFailure();
    }
  }

  @override
  Future<void> savePngToGallery(Uint8List imageBytes) async {
    try {
      if (imageBytes.isEmpty) throw const FormatException('Empty PNG data.');
      if (!await Gal.hasPermission()) {
        final granted = await Gal.requestPermission();
        if (!granted) throw const StatusImageGallerySaveFailure();
      }
      await Gal.putImageBytes(imageBytes, name: 'status');
    } on StatusImageActionFailure {
      rethrow;
    } on Object {
      throw const StatusImageGallerySaveFailure();
    }
  }

  @override
  Future<void> evictCachedImage(String imageUrl) async {
    try {
      await _cacheManager.removeFile(imageUrl);
    } on Object {
      // Ignore cache removal failures when the entry is absent or unavailable.
    }
  }
}
