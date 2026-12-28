import 'dart:async';

import 'package:appearance_repository/appearance_repository.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:dan/app/theme/theme.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/status/services/status_image_actions_service.dart';
import 'package:dan/status/widgets/wechat_status_photo.dart';
import 'package:dan/status/widgets/x_status_photo.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

export 'package:appearance_repository/appearance_repository.dart'
    show StatusPhotoStyle;

export 'package:dan/status/widgets/wechat_status_photo.dart'
    show
        wechatStatusPhotoBorderRadius,
        wechatStatusPhotoDisplaySize,
        wechatStatusPhotoMaxHeight,
        wechatStatusPhotoMaxWidth,
        wechatStatusPhotoMinExtent;
export 'package:dan/status/widgets/x_status_photo.dart'
    show
        xStatusPhotoBorderRadius,
        xStatusPhotoMaxAspectRatio,
        xStatusPhotoMinAspectRatio,
        xStatusPhotoMinExtent;

/// Returns the corner radius used by a status photo style.
double statusPhotoBorderRadiusFor(StatusPhotoStyle style) {
  return switch (style) {
    StatusPhotoStyle.wechat => wechatStatusPhotoBorderRadius,
    StatusPhotoStyle.x => xStatusPhotoBorderRadius,
  };
}

/// Displays a cached status photo.
class StatusPhoto extends StatefulWidget {
  /// Creates an X-style width-filling status photo thumbnail.
  const new x({
    required this.imageUrl,
    required this.semanticLabel,
    required this.heroTag,
    this.onTap,
    super.key,
  }) : _cacheHeight = null,
       _isMomentsPreview = false,
       _showFullImage = false,
       style = StatusPhotoStyle.x;

  /// Creates a WeChat-style bounded single-image thumbnail.
  const new wechat({
    required this.imageUrl,
    required this.semanticLabel,
    required this.heroTag,
    this.onTap,
    super.key,
  }) : _cacheHeight = wechatStatusPhotoMaxHeight,
       _isMomentsPreview = false,
       _showFullImage = false,
       style = StatusPhotoStyle.wechat;

  /// Creates a square thumbnail for a personal Moments album.
  const new moments({
    required this.imageUrl,
    required this.semanticLabel,
    required this.heroTag,
    this.onTap,
    super.key,
  }) : _cacheHeight = wechatStatusPhotoMaxHeight,
       _isMomentsPreview = true,
       _showFullImage = false,
       style = StatusPhotoStyle.wechat;

  /// Creates a width-filling photo that preserves the entire source image.
  const new full({
    required this.imageUrl,
    required this.semanticLabel,
    required this.heroTag,
    required this.style,
    this.onTap,
    super.key,
  }) : _cacheHeight = null,
       _isMomentsPreview = false,
       _showFullImage = true;

  /// Image URL to display.
  final String imageUrl;

  /// Accessible description for the image.
  final String semanticLabel;

  /// Hero tag shared with the full-screen image viewer.
  final String heroTag;

  /// Called when the photo is tapped.
  final VoidCallback? onTap;

  /// Layout and decoration applied to the thumbnail.
  final StatusPhotoStyle style;

  final double? _cacheHeight;
  final bool _isMomentsPreview;
  final bool _showFullImage;

  @override
  State<StatusPhoto> createState() => _StatusPhotoState();
}

class _StatusPhotoState extends State<StatusPhoto> {
  ImageStream? _imageStream;
  ImageStreamListener? _imageListener;
  Size? _imageSize;
  Object? _imageError;
  String? _resolvedImageUrl;
  int? _resolvedCacheWidth;
  int? _resolvedCacheHeight;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveImageSizeIfNeeded();
  }

  @override
  void didUpdateWidget(covariant StatusPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    _resolveImageSizeIfNeeded();
  }

  @override
  void dispose() {
    _removeImageListener();
    super.dispose();
  }

  void _resolveImageSizeIfNeeded() {
    final cacheHeight = _cacheHeightFor(context, widget._cacheHeight);
    final cacheWidth = cacheHeight == null ? _cacheWidthFor(context) : null;
    if (_resolvedImageUrl == widget.imageUrl &&
        _resolvedCacheWidth == cacheWidth &&
        _resolvedCacheHeight == cacheHeight) {
      return;
    }

    _removeImageListener();
    _imageSize = null;
    _imageError = null;
    _resolvedImageUrl = widget.imageUrl;
    _resolvedCacheWidth = cacheWidth;
    _resolvedCacheHeight = cacheHeight;

    final provider = _statusPhotoImageProvider(
      widget.imageUrl,
      cacheWidth: cacheWidth,
      cacheHeight: cacheHeight,
    );
    final stream = provider.resolve(createLocalImageConfiguration(context));
    final listener = ImageStreamListener(
      (imageInfo, _) {
        final size = Size(
          imageInfo.image.width.toDouble(),
          imageInfo.image.height.toDouble(),
        );
        imageInfo.dispose();
        _removeImageListener();
        if (!mounted) return;
        setState(() {
          _imageSize = size;
          _imageError = null;
        });
      },
      onError: (error, _) {
        _removeImageListener();
        if (!mounted) return;
        setState(() {
          _imageError = error;
        });
      },
    );

    _imageStream = stream;
    _imageListener = listener;
    stream.addListener(listener);
  }

  void _removeImageListener() {
    final stream = _imageStream;
    final listener = _imageListener;
    if (stream != null && listener != null) {
      stream.removeListener(listener);
    }
    _imageStream = null;
    _imageListener = null;
  }

  Future<void> _retryImage() async {
    final cacheHeight = _cacheHeightFor(context, widget._cacheHeight);
    final cacheWidth = cacheHeight == null ? _cacheWidthFor(context) : null;
    await Future.wait([
      _statusPhotoImageProvider(
        widget.imageUrl,
        cacheWidth: cacheWidth,
        cacheHeight: cacheHeight,
      ).evict(),
      CachedNetworkImageProvider(widget.imageUrl).evict(),
      _evictDiskCache(widget.imageUrl),
    ]);
    if (!mounted) return;

    _removeImageListener();
    setState(() {
      _imageSize = null;
      _imageError = null;
      _resolvedImageUrl = null;
      _resolvedCacheWidth = null;
      _resolvedCacheHeight = null;
    });
    _resolveImageSizeIfNeeded();
  }

  Future<void> _evictDiskCache(String url) async {
    if (!mounted) return;
    try {
      await context.read<StatusImageActionsService>().evictCachedImage(url);
    } on Object {
      // Ignore when rendered in isolation without StatusImageActionsService.
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final cacheHeight = _cacheHeightFor(context, widget._cacheHeight);
    final cacheWidth = cacheHeight == null ? _cacheWidthFor(context) : null;
    final imageSize = _imageSize;
    final heroTag = widget.heroTag.trim();
    final failureIcon = IconButton(
      style: IconButton.styleFrom(
        overlayColor: AppColors.transparent,
        splashFactory: NoSplash.splashFactory,
      ),
      tooltip: MaterialLocalizations.of(context).refreshIndicatorSemanticLabel,
      color: colorScheme.onSurfaceVariant,
      onPressed: _retryImage,
      icon: Icon(
        Icons.broken_image_outlined,
        size: context.appSizing.scaled(40),
      ),
    );

    Widget buildImage(Size displaySize, BoxFit fit, Alignment alignment) {
      final placeholder = ExcludeSemantics(
        child: AppShimmer(
          semanticLabel: widget.semanticLabel,
          child: ColoredBox(
            color: context.appColors.skeletonBase,
            child: SizedBox(
              width: displaySize.width,
              height: displaySize.height,
            ),
          ),
        ),
      );
      final imageChild = _imageError != null
          ? failureIcon
          : imageSize == null
          ? placeholder
          : CachedNetworkImage(
              imageUrl: widget.imageUrl,
              width: displaySize.width,
              height: displaySize.height,
              memCacheWidth: cacheWidth,
              memCacheHeight: cacheHeight,
              fit: fit,
              alignment: alignment,
              placeholder: (_, _) => placeholder,
              errorWidget: (_, _, _) => failureIcon,
            );
      return heroTag.isEmpty
          ? imageChild
          : Hero(
              tag: heroTag,
              placeholderBuilder: (_, _, child) => child,
              child: imageChild,
            );
    }

    final sourceImageSize = imageSize ?? const Size(4, 3);
    final thumbnailContent = widget._showFullImage
        ? LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.hasBoundedWidth
                  ? constraints.maxWidth
                  : MediaQuery.sizeOf(context).width;
              final displaySize = Size(
                width,
                width / sourceImageSize.aspectRatio,
              );
              final radius = BorderRadius.circular(
                statusPhotoBorderRadiusFor(widget.style),
              );
              return Container(
                width: displaySize.width,
                height: displaySize.height,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: context.appColors.groupedBackground,
                  borderRadius: radius,
                ),
                foregroundDecoration: BoxDecoration(
                  border: Border.all(
                    color: context.appColors.divider,
                    width: 0.5,
                  ),
                  borderRadius: radius,
                ),
                child: buildImage(
                  displaySize,
                  BoxFit.contain,
                  Alignment.center,
                ),
              );
            },
          )
        : widget._isMomentsPreview
        ? ClipRRect(
            borderRadius: BorderRadius.circular(AppLayout.albumPhotoRadius),
            child: SizedBox.square(
              dimension: context.appSizing.scaled(100),
              child: ColoredBox(
                color: context.appColors.groupedBackground,
                child: buildImage(
                  Size.square(context.appSizing.scaled(100)),
                  BoxFit.cover,
                  Alignment.center,
                ),
              ),
            ),
          )
        : switch (widget.style) {
            StatusPhotoStyle.x => XStatusPhoto(
              sourceImageSize: sourceImageSize,
              backgroundColor: context.appColors.groupedBackground,
              imageBuilder: buildImage,
            ),
            StatusPhotoStyle.wechat => WeChatStatusPhoto(
              sourceImageSize: sourceImageSize,
              backgroundColor: context.appColors.groupedBackground,
              imageBuilder: buildImage,
            ),
          };

    return Semantics(
      image: true,
      button: widget.onTap != null,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: thumbnailContent,
      ),
    );
  }
}

int? _cacheHeightFor(BuildContext context, double? size) {
  return size == null
      ? null
      : (size * MediaQuery.devicePixelRatioOf(context)).ceil();
}

int? _cacheWidthFor(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  if (!width.isFinite || width <= 0) return null;
  final scaled = (width * MediaQuery.devicePixelRatioOf(context)).ceil();
  return scaled > 0 ? scaled : null;
}

ImageProvider<Object> _statusPhotoImageProvider(
  String imageUrl, {
  int? cacheWidth,
  int? cacheHeight,
}) {
  return ResizeImage.resizeIfNeeded(
    cacheWidth,
    cacheHeight,
    CachedNetworkImageProvider(imageUrl),
  );
}

/// Returns a stable Hero tag for a status photo.
String statusPhotoHeroTag({
  required String scope,
  required String statusId,
  required String imageUrl,
}) {
  return 'status-photo-$scope-$statusId-$imageUrl';
}
