import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dan/app/navigation/navigation.dart';
import 'package:dan/app/theme/theme.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:dan/status/cubit/status_image_viewer_cubit.dart';
import 'package:dan/status/models/status_image_gallery.dart';
import 'package:dan/status/services/status_image_actions_service.dart';
import 'package:dan/status/widgets/interactive_photo_canvas.dart';
import 'package:dan/status/widgets/status_body_text.dart';
import 'package:dan/status/widgets/status_photo.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remixicon/remixicon.dart';
import 'package:status_repository/status_repository.dart' as status_repository;

const _dismissThreshold = 0.22;
const _dismissFlingVelocity = 1000.0;
const _minimumFlingDistance = 24.0;
const _slideActivationSlop = 8.0;
const _maximumDismissScaleReduction = 0.15;
const _zoomComparisonTolerance = 0.01;
const _minimumDoubleTapZoomFactor = 2.5;
const _maxScaleMultiplier = 4.0;
const _doubleTapZoomDuration = Duration(milliseconds: 220);

/// Shows a status image in an immersive viewer.
class StatusImageViewerPage extends StatelessWidget {
  /// Creates a status image viewer page.
  const new({
    required this.imageUrl,
    required this.heroTag,
    this.previewImageUrl,
    this.fallbackImageUrls = const [],
    this.semanticLabel,
    this.imageProvider,
    this.userId,
    this.statusId,
    this.initialStatus,
    this.gallery,
    super.key,
  });

  /// Full-size image URL to display.
  final String imageUrl;

  /// Cached thumbnail or feed image URL used for Hero flight while [imageUrl]
  /// loads.
  final String? previewImageUrl;

  /// Ordered fallback image URLs tried automatically when [imageUrl] fails.
  final List<String> fallbackImageUrls;

  /// Accessible description for the image.
  final String? semanticLabel;

  /// Hero tag shared with the source thumbnail.
  final String heroTag;

  /// Author of the status linked from an album preview.
  final String? userId;

  /// Status linked from an album preview; absent for other image previews.
  final String? statusId;

  /// Existing status passed through to detail without fetching it again.
  final status_repository.Status? initialStatus;

  /// Loaded album photos available for horizontal paging.
  final StatusImageGallery? gallery;

  /// Overrides the network image provider in tests.
  @visibleForTesting
  final ImageProvider<Object>? imageProvider;

  @override
  Widget build(BuildContext context) {
    final photos = gallery?.statuses;
    final initialIndex = photos?.indexWhere((status) => status.id == statusId);
    final selectedStatus = gallery?.statusFor(statusId) ?? initialStatus;
    return BlocProvider(
      create: (context) => StatusImageViewerCubit(
        imageActionsService: context.read<StatusImageActionsService>(),
      ),
      child:
          photos != null &&
              photos.length > 1 &&
              initialIndex != null &&
              initialIndex >= 0
          ? _StatusImageGalleryView(
              photos: photos,
              initialIndex: initialIndex,
              imageProvider: imageProvider,
            )
          : StatusImageViewerView(
              imageUrl: imageUrl,
              fallbackImageUrls: [
                ...fallbackImageUrls,
                ...?selectedStatus?.photo?.fallbackChain,
              ],
              heroTag: heroTag,
              semanticLabel: semanticLabel,
              imageProvider: imageProvider,
              previewImageUrl: previewImageUrl ?? initialStatus?.photo?.image,
              createdAt: gallery == null ? null : selectedStatus?.createdAt,
              onViewStatus:
                  userId != null &&
                      userId!.trim().isNotEmpty &&
                      statusId != null &&
                      statusId!.trim().isNotEmpty
                  ? () => unawaited(
                      context.pushNamed<void>(
                        AppRouteName.statusDetail,
                        pathParameters: {
                          'userId': userId!,
                          'statusId': statusId!,
                        },
                        extra: initialStatus,
                      ),
                    )
                  : null,
            ),
    );
  }
}

class _StatusImageGalleryView extends StatefulWidget {
  const new({
    required this.photos,
    required this.initialIndex,
    this.imageProvider,
  });

  final List<status_repository.Status> photos;
  final int initialIndex;
  final ImageProvider<Object>? imageProvider;

  @override
  State<_StatusImageGalleryView> createState() =>
      _StatusImageGalleryViewState();
}

class _StatusImageGalleryViewState extends State<_StatusImageGalleryView> {
  late final _controller = PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;
  bool _isDismissing = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return InteractivePhotoGalleryScope(
      axis: Axis.horizontal,
      child: PageView.builder(
        controller: _controller,
        physics: _isDismissing ? const NeverScrollableScrollPhysics() : null,
        itemCount: widget.photos.length,
        onPageChanged: (index) => setState(() => _index = index),
        itemBuilder: (context, index) {
          final status = widget.photos[index];
          return HeroMode(
            enabled: index == _index,
            child: StatusImageViewerView(
              key: ValueKey(status.id),
              imageUrl: status.photo!.origin,
              fallbackImageUrls: status.photo!.fallbackChain,
              imageProvider: widget.imageProvider,
              isActive: index == _index,
              onDismissGestureChanged: (isDismissing) {
                if (_isDismissing == isDismissing) return;
                setState(() => _isDismissing = isDismissing);
              },
              heroTag: statusPhotoHeroTag(
                scope: 'monthly-photos',
                statusId: status.id,
                imageUrl: status.photo!.origin,
              ),
              semanticLabel: statusHtmlToPlainText(status.text),
              previewImageUrl: status.photo!.image,
              createdAt: status.createdAt,
              onViewStatus: () => unawaited(
                context.pushNamed<void>(
                  AppRouteName.statusDetail,
                  pathParameters: {
                    'userId': status.author.id.isEmpty
                        ? 'unknown'
                        : status.author.id,
                    'statusId': status.id,
                  },
                  extra: status,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Renders the immersive viewer state and dispatches image actions.
class StatusImageViewerView extends StatefulWidget {
  const new({
    required this.imageUrl,
    required this.heroTag,
    this.fallbackImageUrls = const [],
    this.semanticLabel,
    this.imageProvider,
    this.onViewStatus,
    this.previewImageUrl,
    this.createdAt,
    this.isActive = true,
    this.onDismissGestureChanged,
    super.key,
  }) : onClose = null;

  /// Uses the status viewer interactions for a local, unpublished image.
  const new local({
    required this.imageProvider,
    required this.onClose,
    required this.heroTag,
    this.semanticLabel,
    super.key,
  }) : imageUrl = '',
       fallbackImageUrls = const [],
       previewImageUrl = null,
       createdAt = null,
       isActive = true,
       onDismissGestureChanged = null,
       onViewStatus = null;

  /// Full-size image URL to display.
  final String imageUrl;

  /// Ordered fallback image URLs tried automatically when [imageUrl] fails.
  final List<String> fallbackImageUrls;

  /// Accessible description for the image.
  final String? semanticLabel;

  /// Hero tag shared with the source thumbnail.
  final String heroTag;

  /// Image source for a local preview, or a test override for a status.
  final ImageProvider<Object>? imageProvider;

  /// Closes a local image preview without navigating to a status route.
  final VoidCallback? onClose;

  /// Opens the status associated with an album photo.
  final VoidCallback? onViewStatus;

  /// Album thumbnail used for the Hero flight while the full image loads.
  final String? previewImageUrl;

  /// Posting time shown over a photo opened from the album.
  final String? createdAt;

  /// Whether this photo is currently visible and should show action feedback.
  final bool isActive;

  /// Prevents gallery paging while this photo is dragged out or returning.
  final ValueChanged<bool>? onDismissGestureChanged;

  @override
  State<StatusImageViewerView> createState() => _StatusImageViewerViewState();
}

class _StatusImageViewerViewState extends State<StatusImageViewerView>
    with SingleTickerProviderStateMixin {
  late final InteractivePhotoController _photoController;
  late final AnimationController _zoomAnimationController;
  late final CurvedAnimation _zoomCurve;

  Animation<double>? _zoomScaleAnimation;
  Animation<Offset>? _zoomPositionAnimation;
  ImageStream? _imageStream;
  ImageStreamListener? _imageStreamListener;
  Size? _imageSize;
  ImageStream? _previewImageStream;
  ImageStreamListener? _previewImageStreamListener;
  String? _resolvedPreviewUrl;
  int? _resolvedPreviewCacheWidth;
  int? _resolvedPreviewCacheHeight;
  Size? _previewImageSize;
  bool _hasImageError = false;
  Size? _viewportSize;
  String? _resolvedImageUrl;
  ImageProvider<Object>? _resolvedImageProvider;
  double? _initialScale;
  final ValueNotifier<double> _dismissProgress = ValueNotifier(0);
  double _slideOffset = 0;
  bool _isSlidingOut = false;
  bool _isSlideResetAnimating = false;
  bool _isClosing = false;
  int _reloadCount = 0;
  int _activeUrlIndex = 0;
  final _activePointers = <int>{};
  Animation<double>? _openingPreviewAnimation;
  bool _keepOpeningPreview = false;
  int? _slidePointer;
  Offset? _slideStartPosition;
  Offset? _lastSlidePointerPosition;
  VelocityTracker? _slideVelocityTracker;

  @override
  void initState() {
    super.initState();
    _photoController = InteractivePhotoController();
    _zoomAnimationController = AnimationController(
      vsync: this,
      duration: _doubleTapZoomDuration,
    )..addListener(_handleZoomAnimationTick);
    _zoomCurve = CurvedAnimation(
      parent: _zoomAnimationController,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void didUpdateWidget(covariant StatusImageViewerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.imageUrl != oldWidget.imageUrl ||
        widget.previewImageUrl != oldWidget.previewImageUrl ||
        !listEquals(widget.fallbackImageUrls, oldWidget.fallbackImageUrls) ||
        widget.imageProvider != oldWidget.imageProvider) {
      _activeUrlIndex = 0;
      _resolveImageSizeIfNeeded();
      _resolvePreviewImageSizeIfNeeded();
      _initialScale = null;
      _reloadCount = 0;
      _resetPhotoView();
    }
  }

  List<String> get _candidateUrls {
    final urls = <String>[];
    void addIfValid(String? candidate) {
      final trimmed = candidate?.trim();
      if (trimmed != null && trimmed.isNotEmpty && !urls.contains(trimmed)) {
        urls.add(trimmed);
      }
    }

    addIfValid(widget.imageUrl);
    widget.fallbackImageUrls.forEach(addIfValid);
    addIfValid(widget.previewImageUrl);
    return urls;
  }

  String get _activeImageUrl {
    final candidates = _candidateUrls;
    if (candidates.isEmpty) return '';
    final index = _activeUrlIndex.clamp(0, candidates.length - 1);
    return candidates[index];
  }

  String? get _effectivePreviewImageUrl {
    final preview = widget.previewImageUrl?.trim();
    if (preview != null && preview.isNotEmpty) return preview;
    final imageUrl = widget.imageUrl.trim();
    if (imageUrl.isNotEmpty) return imageUrl;
    return null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveImageSizeIfNeeded();
    _resolvePreviewImageSizeIfNeeded();
    final route = ModalRoute.of(context);
    final animation = route?.animation;
    // Hero measures the destination offstage with a completed proxy animation
    // before the real entrance animation starts. Include that first frame.
    if (_openingPreviewAnimation == null &&
        _imageSize == null &&
        _effectivePreviewImageUrl != null &&
        widget.heroTag.trim().isNotEmpty &&
        animation != null &&
        (route!.offstage ||
            animation.status == AnimationStatus.forward ||
            animation.status == AnimationStatus.dismissed)) {
      _openingPreviewAnimation = animation;
      _keepOpeningPreview = true;
      animation.addStatusListener(_handleOpeningPreviewStatus);
    }
  }

  void _handleOpeningPreviewStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    _openingPreviewAnimation?.removeStatusListener(_handleOpeningPreviewStatus);
    setState(() => _keepOpeningPreview = false);
  }

  @override
  void dispose() {
    _openingPreviewAnimation?.removeStatusListener(_handleOpeningPreviewStatus);
    _removeImageStreamListener();
    _removePreviewImageStreamListener();
    _dismissProgress.dispose();
    _photoController.dispose();
    _zoomAnimationController.removeListener(_handleZoomAnimationTick);
    _zoomCurve.dispose();
    _zoomAnimationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final imageUrl = _activeImageUrl;
    final semanticLabel = widget.semanticLabel?.trim();
    final resolvedSemanticLabel = semanticLabel == null || semanticLabel.isEmpty
        ? imageUrl
        : semanticLabel;
    final heroTag = widget.heroTag.trim();
    final statusPhotoBorderRadius = widget.onClose == null
        ? statusPhotoBorderRadiusFor(context.appStatusPhotoStyle)
        : xStatusPhotoBorderRadius;
    final isDismissing = _isClosing || _isSlidingOut;
    final slideAnimationDuration = _isSlideResetAnimating
        ? Durations.medium2
        : Duration.zero;
    final createdAt = widget.createdAt;
    final dateLabel =
        createdAt != null && tryParseFanfouCreatedAt(createdAt) != null
        ? formatFanfouCalendarDate(createdAt)
        : null;

    final viewer = AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: AppColors.transparent,
        systemNavigationBarColor: AppColors.imageViewerBackground,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: AppColors.transparent,
        body: Stack(
          fit: StackFit.expand,
          children: [
            ValueListenableBuilder<double>(
              valueListenable: _dismissProgress,
              builder: (context, dismissProgress, _) => AnimatedContainer(
                duration: slideAnimationDuration,
                curve: Easing.standard,
                color: AppColors.imageViewerBackground.withValues(
                  alpha: 1 - dismissProgress,
                ),
              ),
            ),
            if (imageUrl.isEmpty && widget.imageProvider == null)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _close,
                child: const _ImageViewerFailureIcon(),
              )
            else
              Listener(
                key: const Key('status-image-viewer-gesture-layer'),
                behavior: HitTestBehavior.opaque,
                onPointerDown: _handlePointerDown,
                onPointerMove: _handlePointerMove,
                onPointerUp: _handlePointerUp,
                onPointerCancel: _handlePointerCancel,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final viewportSize = constraints.biggest;
                    final imageSize = _imageSize;
                    final imageProvider = _imageProviderFor(imageUrl);
                    _viewportSize = viewportSize;
                    final usesWidthFit =
                        imageSize != null &&
                        statusImageViewerUsesWidthFitFor(
                          imageSize: imageSize,
                          viewportSize: viewportSize,
                        );
                    final initialScale = imageSize == null
                        ? 1.0
                        : statusImageViewerInitialScaleFor(
                            imageSize: imageSize,
                            viewportSize: viewportSize,
                          );
                    final maxScale = imageSize == null
                        ? _maxScaleMultiplier
                        : interactivePhotoMaxScaleFor(
                            imageSize: imageSize,
                            viewportSize: viewportSize,
                          );
                    final basePosition = usesWidthFit
                        ? Alignment.topCenter
                        : Alignment.center;
                    final imageBounds = imageSize == null
                        ? null
                        : basePosition.inscribe(
                            imageSize * initialScale,
                            Offset.zero & viewportSize,
                          );

                    // Keep the same Hero mounted for the entire flight.
                    // Replacing the loading Hero when decoding finishes
                    // would reveal a second image underneath it.
                    final photoContent = _keepOpeningPreview
                        ? _buildLoadingPreview(
                            heroTag,
                            viewportSize: viewportSize,
                          )
                        : InteractivePhotoCanvas(
                            key: ValueKey(
                              'status-image-viewer-photo-$_reloadCount',
                            ),
                            imageProvider: imageProvider,
                            imageSize: imageSize,
                            hasError: _hasImageError,
                            controller: _photoController,
                            semanticLabel: resolvedSemanticLabel,
                            heroTag: heroTag.isEmpty ? null : heroTag,
                            heroFlightShuttleBuilder: isDismissing
                                ? (_, _, _, _, toHeroContext) =>
                                      _buildRoundedHeroShuttle(
                                        toHeroContext: toHeroContext,
                                        borderRadius: statusPhotoBorderRadius,
                                      )
                                : null,
                            initialScale: initialScale,
                            minScale: initialScale,
                            maxScale: maxScale,
                            basePosition: basePosition,
                            disableGestures: isDismissing,
                            loadingBuilder: (_) => _buildLoadingPreview(
                              heroTag,
                              viewportSize: viewportSize,
                            ),
                            errorBuilder: (_) =>
                                _ImageViewerFailureIcon(onTap: _reloadImage),
                            onTap: _close,
                            onDoubleTapAt: _handleDoubleTapAt,
                          );

                    return GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onLongPressStart: isDismissing
                          ? null
                          : widget.onClose == null
                          ? (_) => unawaited(_showImageActions(context))
                          // Consume a draft long press without treating its
                          // release as a tap to close the preview.
                          : (_) {},
                      child: ValueListenableBuilder<double>(
                        valueListenable: _dismissProgress,
                        child: photoContent,
                        builder: (context, dismissProgress, child) {
                          final imageScale =
                              1 -
                              (dismissProgress * _maximumDismissScaleReduction);
                          return AnimatedSlide(
                            duration: slideAnimationDuration,
                            curve: Easing.standard,
                            offset: Offset(0, dismissProgress),
                            onEnd: _handleSlideAnimationEnd,
                            child: AnimatedScale(
                              duration: slideAnimationDuration,
                              curve: Easing.standard,
                              scale: imageScale,
                              child: TweenAnimationBuilder<double>(
                                tween: Tween(
                                  end: isDismissing && imageBounds != null
                                      ? statusPhotoBorderRadius / imageScale
                                      : 0,
                                ),
                                duration: slideAnimationDuration,
                                curve: Easing.standard,
                                builder: (context, borderRadius, innerChild) {
                                  if (borderRadius <= 0 ||
                                      imageBounds == null) {
                                    return innerChild!;
                                  }

                                  return ClipRRect(
                                    key: const Key(
                                      'status-image-viewer-rounded-photo',
                                    ),
                                    clipper: _StatusImageViewerClipper(
                                      imageBounds: imageBounds,
                                      borderRadius: borderRadius,
                                    ),
                                    child: innerChild,
                                  );
                                },
                                child: child,
                              ),
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
              ),
            if (dateLabel != null)
              PositionedDirectional(
                start: AppSpacing.lg,
                end: AppSpacing.lg,
                top: AppSpacing.md,
                child: IgnorePointer(
                  child: SafeArea(
                    bottom: false,
                    child: AnimatedOpacity(
                      opacity: isDismissing ? 0 : 1,
                      duration: Durations.short2,
                      child: Text(
                        dateLabel,
                        textAlign: TextAlign.center,
                        style: context.appTypography.statusBody.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w400,
                          shadows: const [
                            Shadow(blurRadius: 8, color: Colors.black54),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (widget.onViewStatus != null)
              PositionedDirectional(
                end: AppSpacing.md,
                bottom: AppSpacing.lg,
                child: SafeArea(
                  top: false,
                  child: IgnorePointer(
                    ignoring: isDismissing,
                    child: AnimatedOpacity(
                      opacity: isDismissing ? 0 : 1,
                      duration: Durations.short2,
                      child: FilledButton(
                        onPressed: widget.onViewStatus,
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF737373)
                              .withValues(alpha: 0.6),
                          foregroundColor: Colors.white,
                          tapTargetSize: MaterialTapTargetSize.padded,
                          textStyle: context.appTypography.statusHandle
                              .copyWith(
                                leadingDistribution:
                                    TextLeadingDistribution.even,
                              ),
                          padding: const EdgeInsetsDirectional.symmetric(
                            horizontal: AppSpacing.sm,
                          ),
                          shape: const StadiumBorder(),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: context.appSizing.scaled(AppSpacing.xxs),
                          children: [
                            Text(context.l10n.statusImageViewerViewStatusLabel),
                            Image.asset(
                              'assets/icons/arrow-right.png',
                              height: context.appSizing.scaled(8),
                              fit: BoxFit.fitHeight,
                              color: Colors.white,
                              colorBlendMode: BlendMode.srcIn,
                              excludeFromSemantics: true,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    if (widget.onClose != null) return viewer;
    return BlocListener<StatusImageViewerCubit, StatusImageViewerState>(
      listenWhen: (previous, current) =>
          widget.isActive &&
          previous.status != current.status &&
          (current.status == StatusImageViewerActionStatus.success ||
              current.status == StatusImageViewerActionStatus.failure),
      listener: (context, state) {
        showAppToast(
          context,
          state.status == StatusImageViewerActionStatus.success
              ? context.l10n.statusImageViewerSavedToGalleryLabel
              : context.l10n.statusImageViewerActionFailureLabel,
        );
      },
      child: viewer,
    );
  }

  Widget _buildLoadingPreview(String heroTag, {required Size viewportSize}) {
    final previewSpec = _resolvePreviewCacheSpec();
    if (previewSpec == null || heroTag.isEmpty) {
      return const SizedBox.expand();
    }

    final previewSize = _previewImageSize ?? _imageSize;
    final usesWidthFit =
        previewSize != null &&
        statusImageViewerUsesWidthFitFor(
          imageSize: previewSize,
          viewportSize: viewportSize,
        );

    // InteractivePhotoCanvas only creates its Hero once the full image is
    // decoded. Keep a matching Hero available on the first frame using the
    // already-cached thumbnail or preview image so first-tap Hero flights
    // always run without waiting for full-resolution decoding.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _close,
      child: Hero(
        tag: heroTag,
        transitionOnUserGestures: true,
        child: CachedNetworkImage(
          imageUrl: previewSpec.url,
          memCacheWidth: previewSpec.memCacheWidth,
          memCacheHeight: previewSpec.memCacheHeight,
          fit: usesWidthFit ? BoxFit.fitWidth : BoxFit.contain,
          alignment: usesWidthFit ? Alignment.topCenter : Alignment.center,
          fadeInDuration: Duration.zero,
          fadeOutDuration: Duration.zero,
          placeholder: (_, _) => const SizedBox.expand(),
          errorWidget: (_, _, _) => const SizedBox.expand(),
        ),
      ),
    );
  }

  ({String url, int? memCacheWidth, int? memCacheHeight})?
  _resolvePreviewCacheSpec() {
    final fallbackUrl = _effectivePreviewImageUrl;
    if (fallbackUrl == null) return null;

    final dpr = MediaQuery.devicePixelRatioOf(context);
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final cacheHeight = (wechatStatusPhotoMaxHeight * dpr).ceil();
    final cacheWidth = viewportWidth.isFinite && viewportWidth > 0
        ? (viewportWidth * dpr).ceil()
        : null;

    final previewUrl = widget.previewImageUrl?.trim();
    final fullUrl = widget.imageUrl.trim();
    final candidateUrls = <String>[
      if (previewUrl != null && previewUrl.isNotEmpty) previewUrl,
      if (fullUrl.isNotEmpty && fullUrl != previewUrl) fullUrl,
    ];

    final imageCache = PaintingBinding.instance.imageCache;
    bool isCachedInMemory(ImageProvider<Object> provider) {
      Object? cacheKey;
      unawaited(
        provider.obtainKey(ImageConfiguration.empty).then((key) {
          cacheKey = key;
        }),
      );
      if (cacheKey == null) return false;
      final status = imageCache.statusForKey(cacheKey!);
      return status.keepAlive;
    }

    for (final url in candidateUrls) {
      final base = CachedNetworkImageProvider(url);
      if (cacheWidth != null &&
          isCachedInMemory(
            ResizeImage.resizeIfNeeded(cacheWidth, null, base),
          )) {
        return (url: url, memCacheWidth: cacheWidth, memCacheHeight: null);
      }
      if (isCachedInMemory(
        ResizeImage.resizeIfNeeded(null, cacheHeight, base),
      )) {
        return (url: url, memCacheWidth: null, memCacheHeight: cacheHeight);
      }
      if (isCachedInMemory(base)) {
        return (url: url, memCacheWidth: null, memCacheHeight: null);
      }
    }

    return (url: fallbackUrl, memCacheWidth: null, memCacheHeight: cacheHeight);
  }

  void _resetPhotoView() {
    _zoomAnimationController.stop();
    _photoController.reset();
  }

  void _handleDoubleTapAt(Offset tapPoint) {
    final imageSize = _imageSize;
    final viewportSize = _viewportSize;
    if (imageSize == null || viewportSize == null) return;

    final initialScale = statusImageViewerInitialScaleFor(
      imageSize: imageSize,
      viewportSize: viewportSize,
    );
    final rawCurrentScale = _photoController.scale;
    final currentScale =
        rawCurrentScale != null &&
            rawCurrentScale.isFinite &&
            rawCurrentScale > 0
        ? rawCurrentScale
        : initialScale;
    final currentPosition = _photoController.position;
    final isZoomedIn = currentScale > initialScale + _zoomComparisonTolerance;

    final targetScale = isZoomedIn
        ? initialScale
        : statusImageViewerDoubleTapScaleFor(
            imageSize: imageSize,
            viewportSize: viewportSize,
          );
    final usesWidthFit = statusImageViewerUsesWidthFitFor(
      imageSize: imageSize,
      viewportSize: viewportSize,
    );
    final basePosition = usesWidthFit ? Alignment.topCenter : Alignment.center;

    final targetPosition = isZoomedIn && !usesWidthFit
        ? Offset.zero
        : statusImageViewerZoomPositionFor(
            imageSize: imageSize,
            viewportSize: viewportSize,
            basePosition: basePosition,
            fromScale: currentScale,
            toScale: targetScale,
            currentPosition: currentPosition,
            focalPoint: tapPoint,
          );

    _zoomScaleAnimation = Tween<double>(
      begin: currentScale,
      end: targetScale,
    ).animate(_zoomCurve);
    _zoomPositionAnimation = Tween<Offset>(
      begin: currentPosition,
      end: targetPosition,
    ).animate(_zoomCurve);

    _zoomAnimationController.forward(from: 0);
  }

  void _handleZoomAnimationTick() {
    final scaleAnimation = _zoomScaleAnimation;
    final positionAnimation = _zoomPositionAnimation;
    if (scaleAnimation == null || positionAnimation == null) return;
    _photoController.setTransform(
      scale: scaleAnimation.value,
      position: positionAnimation.value,
    );
  }

  bool _isSlideOutEligible() {
    final value = _photoController.value;
    if (value.position.dy < -_zoomComparisonTolerance) return false;
    final scale = value.scale;
    if (scale == null || !scale.isFinite || scale <= 0) return true;

    final imageSize = _imageSize;
    final viewportSize = _viewportSize;
    final initialScale = imageSize == null || viewportSize == null
        ? _initialScale ??= scale
        : statusImageViewerInitialScaleFor(
            imageSize: imageSize,
            viewportSize: viewportSize,
          );
    return scale <= initialScale + _zoomComparisonTolerance;
  }

  void _handlePointerDown(PointerDownEvent event) {
    _zoomAnimationController.stop();
    _activePointers.add(event.pointer);
    if (_activePointers.length != 1) {
      _cancelSlideTracking(resetSlide: _isSlidingOut);
      return;
    }

    // The reset animation targets the resting position, so a new gesture can
    // safely interrupt it and start tracking immediately.
    if (_isSlideResetAnimating) {
      setState(() => _isSlideResetAnimating = false);
      widget.onDismissGestureChanged?.call(false);
    }

    _slidePointer = event.pointer;
    _slideStartPosition = event.position;
    _lastSlidePointerPosition = event.position;
    _slideVelocityTracker = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _slidePointer || _activePointers.length != 1) return;

    final lastPosition = _lastSlidePointerPosition;
    _lastSlidePointerPosition = event.position;
    _slideVelocityTracker?.addPosition(event.timeStamp, event.position);
    if (lastPosition == null) return;

    final delta = event.position - lastPosition;
    if (!_isSlidingOut) {
      if (!_isSlideOutEligible()) return;
      final startPosition = _slideStartPosition;
      final totalDelta = startPosition == null
          ? delta
          : event.position - startPosition;
      final isDraggingDown =
          totalDelta.dy > _slideActivationSlop &&
          totalDelta.dy.abs() > totalDelta.dx.abs();
      if (!isDraggingDown) return;

      // Include the movement used to establish the direction so the first
      // frame of the dismissal does not get lost to gesture jitter.
      final viewportHeight = _viewportSize?.height ?? 0;
      if (viewportHeight <= 0) return;
      final slideOffset = totalDelta.dy.clamp(0.0, viewportHeight);
      _slideOffset = slideOffset;
      _dismissProgress.value = slideOffset / viewportHeight;
      setState(() {
        _isSlidingOut = true;
        _isSlideResetAnimating = false;
      });
      widget.onDismissGestureChanged?.call(true);
      return;
    }

    final viewportHeight = _viewportSize?.height ?? 0;
    if (viewportHeight <= 0) return;

    final slideOffset = (_slideOffset + delta.dy).clamp(0.0, viewportHeight);
    _slideOffset = slideOffset;
    _dismissProgress.value = slideOffset / viewportHeight;
  }

  void _handlePointerUp(PointerUpEvent event) {
    _activePointers.remove(event.pointer);
    if (event.pointer != _slidePointer) return;

    _slideVelocityTracker?.addPosition(event.timeStamp, event.position);
    _finishSlide();
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    _activePointers.remove(event.pointer);
    if (event.pointer != _slidePointer) return;

    _cancelSlideTracking(resetSlide: _isSlidingOut);
  }

  void _finishSlide() {
    final velocity =
        _slideVelocityTracker?.getVelocity().pixelsPerSecond.dy ?? 0;
    final viewportHeight = _viewportSize?.height ?? 0;
    final shouldClose = statusImageViewerShouldPopForSlide(
      distance: _slideOffset,
      viewportHeight: viewportHeight,
      velocity: velocity,
    );
    final wasSlidingOut = _isSlidingOut;
    _clearSlideTracking();

    if (wasSlidingOut && shouldClose) {
      _close();
      return;
    }
    if (wasSlidingOut) _resetSlide();
  }

  void _cancelSlideTracking({required bool resetSlide}) {
    _clearSlideTracking();
    if (resetSlide) _resetSlide();
  }

  void _clearSlideTracking() {
    _slidePointer = null;
    _slideStartPosition = null;
    _lastSlidePointerPosition = null;
    _slideVelocityTracker = null;
  }

  void _resetSlide() {
    if (!mounted) return;
    if (_dismissProgress.value <= 0) {
      _slideOffset = 0;
      _dismissProgress.value = 0;
      setState(() {
        _isSlidingOut = false;
        _isSlideResetAnimating = false;
      });
      widget.onDismissGestureChanged?.call(false);
      return;
    }

    _slideOffset = 0;
    _dismissProgress.value = 0;
    setState(() {
      _isSlidingOut = false;
      _isSlideResetAnimating = true;
    });
  }

  void _handleSlideAnimationEnd() {
    if (!_isSlideResetAnimating || _dismissProgress.value != 0 || !mounted) {
      return;
    }
    setState(() => _isSlideResetAnimating = false);
    widget.onDismissGestureChanged?.call(false);
  }

  Future<void> _reloadImage() async {
    final candidates = _candidateUrls;
    if (widget.imageProvider != null) {
      await widget.imageProvider!.evict();
    } else {
      await Future.wait([
        for (final url in candidates) ...[
          CachedNetworkImageProvider(url).evict(),
          _evictDiskCache(url),
        ],
      ]);
    }
    if (!mounted) return;

    _resolvedImageUrl = null;
    _resolvedImageProvider = null;
    setState(() {
      _activeUrlIndex = 0;
      _imageSize = null;
      _hasImageError = false;
      _initialScale = null;
      _reloadCount += 1;
    });
    _resolveImageSizeIfNeeded();
  }

  Future<void> _evictDiskCache(String url) async {
    if (!mounted) return;
    try {
      await context.read<StatusImageViewerCubit>().evictCachedImage(url);
    } on Object {
      // Ignore when the viewer is rendered standalone without a cubit.
    }
  }

  void _resolveImageSizeIfNeeded() {
    final imageUrl = _activeImageUrl;
    final imageProvider = _imageProviderFor(imageUrl);
    if (_resolvedImageUrl == imageUrl &&
        _resolvedImageProvider == imageProvider) {
      return;
    }

    _removeImageStreamListener();
    _resolvedImageUrl = imageUrl;
    _resolvedImageProvider = imageProvider;
    _imageSize = null;
    _hasImageError = false;
    if (imageUrl.isEmpty && widget.imageProvider == null) return;

    var isSync = true;
    final stream = imageProvider.resolve(
      createLocalImageConfiguration(context),
    );
    final listener = ImageStreamListener(
      (imageInfo, _) {
        final size = Size(
          imageInfo.image.width.toDouble(),
          imageInfo.image.height.toDouble(),
        );
        imageInfo.dispose();
        _removeImageStreamListener();
        if (!mounted) return;

        if (isSync) {
          _imageSize = size;
          _hasImageError = false;
          _initialScale = null;
        } else {
          _resetPhotoView();
          setState(() {
            _imageSize = size;
            _hasImageError = false;
            _initialScale = null;
          });
        }
      },
      onError: (error, _) {
        _removeImageStreamListener();
        if (kDebugMode) {
          debugPrint('StatusImageViewer failed to load $imageUrl: $error');
        }
        if (widget.imageProvider == null && imageUrl.isNotEmpty) {
          unawaited(imageProvider.evict());
          unawaited(_evictDiskCache(imageUrl));
        }
        if (!mounted) return;

        final canFallback =
            widget.imageProvider == null &&
            _activeUrlIndex + 1 < _candidateUrls.length;
        if (canFallback) {
          if (isSync) {
            _activeUrlIndex += 1;
            _imageSize = null;
            _hasImageError = false;
          } else {
            setState(() {
              _activeUrlIndex += 1;
              _imageSize = null;
              _hasImageError = false;
            });
          }
          _resolveImageSizeIfNeeded();
          return;
        }

        if (isSync) {
          _imageSize = null;
          _hasImageError = true;
        } else {
          setState(() {
            _imageSize = null;
            _hasImageError = true;
          });
        }
      },
    );

    _imageStream = stream;
    _imageStreamListener = listener;
    stream.addListener(listener);
    isSync = false;
  }

  void _removeImageStreamListener() {
    final stream = _imageStream;
    final listener = _imageStreamListener;
    if (stream != null && listener != null) {
      stream.removeListener(listener);
    }
    _imageStream = null;
    _imageStreamListener = null;
  }

  void _resolvePreviewImageSizeIfNeeded() {
    if (widget.imageProvider != null || _imageSize != null) {
      _removePreviewImageStreamListener();
      return;
    }
    final previewSpec = _resolvePreviewCacheSpec();
    if (previewSpec == null) {
      _removePreviewImageStreamListener();
      _resolvedPreviewUrl = null;
      _resolvedPreviewCacheWidth = null;
      _resolvedPreviewCacheHeight = null;
      _previewImageSize = null;
      return;
    }
    if (_resolvedPreviewUrl == previewSpec.url &&
        _resolvedPreviewCacheWidth == previewSpec.memCacheWidth &&
        _resolvedPreviewCacheHeight == previewSpec.memCacheHeight) {
      return;
    }

    _removePreviewImageStreamListener();
    _resolvedPreviewUrl = previewSpec.url;
    _resolvedPreviewCacheWidth = previewSpec.memCacheWidth;
    _resolvedPreviewCacheHeight = previewSpec.memCacheHeight;
    _previewImageSize = null;

    final previewProvider = ResizeImage.resizeIfNeeded(
      previewSpec.memCacheWidth,
      previewSpec.memCacheHeight,
      CachedNetworkImageProvider(previewSpec.url),
    );
    var isSync = true;
    final stream = previewProvider.resolve(
      createLocalImageConfiguration(context),
    );
    final listener = ImageStreamListener((imageInfo, _) {
      final size = Size(
        imageInfo.image.width.toDouble(),
        imageInfo.image.height.toDouble(),
      );
      imageInfo.dispose();
      _removePreviewImageStreamListener();
      if (!mounted) return;
      if (isSync) {
        _previewImageSize = size;
      } else {
        setState(() => _previewImageSize = size);
      }
    }, onError: (_, _) => _removePreviewImageStreamListener());

    _previewImageStream = stream;
    _previewImageStreamListener = listener;
    stream.addListener(listener);
    isSync = false;
  }

  void _removePreviewImageStreamListener() {
    final stream = _previewImageStream;
    final listener = _previewImageStreamListener;
    if (stream != null && listener != null) {
      stream.removeListener(listener);
    }
    _previewImageStream = null;
    _previewImageStreamListener = null;
  }

  ImageProvider<Object> _imageProviderFor(String imageUrl) {
    return widget.imageProvider ?? CachedNetworkImageProvider(imageUrl);
  }

  void _close() {
    if (_isClosing || !mounted) return;
    setState(() => _isClosing = true);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      final onClose = widget.onClose;
      if (onClose != null) {
        onClose();
        return;
      }

      if (context.canPop()) {
        context.pop();
        return;
      }

      context.goNamed(AppRouteName.home);
    });
  }

  Future<void> _showImageActions(BuildContext context) {
    final l10n = context.l10n;
    final screenSize = MediaQuery.sizeOf(context);
    final sharePositionOrigin = Rect.fromCenter(
      center: Offset(screenSize.width / 2, screenSize.height / 2),
      width: 1,
      height: 1,
    );
    return showAppActionSheet(
      context,
      sheetKey: const Key('status-image-viewer-action-sheet'),
      groups: [
        AppActionSheetGroup(
          key: const Key('status-image-viewer-action-group'),
          dividerKeys: const [Key('status-image-viewer-action-divider')],
          children: [
            AppActionSheetItem(
              key: const Key('status-image-viewer-save-action'),
              label: l10n.statusImageViewerSaveLabel,
              icon: RemixIcons.download_line,
              onPressed: () => unawaited(
                context.read<StatusImageViewerCubit>().saveToGalleryRequested(
                  _activeImageUrl,
                ),
              ),
            ),
            AppActionSheetItem(
              key: const Key('status-image-viewer-share-action'),
              label: l10n.statusImageViewerShareLabel,
              icon: RemixIcons.share_box_line,
              onPressed: () => unawaited(
                context.read<StatusImageViewerCubit>().shareRequested(
                  _activeImageUrl,
                  sharePositionOrigin: sharePositionOrigin,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Returns whether a downward slide should close the image viewer.
@visibleForTesting
bool statusImageViewerShouldPopForSlide({
  required double distance,
  required double viewportHeight,
  required double velocity,
}) {
  if (distance <= 0 || viewportHeight <= 0) return false;

  return distance / viewportHeight >= _dismissThreshold ||
      (distance >= _minimumFlingDistance && velocity >= _dismissFlingVelocity);
}

/// Returns whether an image needs width-fit presentation to avoid appearing
/// narrower than the viewport when fully contained.
@visibleForTesting
bool statusImageViewerUsesWidthFitFor({
  required Size imageSize,
  required Size viewportSize,
}) {
  if (!_isValidSize(imageSize) || !_isValidSize(viewportSize)) return false;

  return imageSize.aspectRatio < viewportSize.aspectRatio;
}

/// Returns the initial scale for an image and viewport.
@visibleForTesting
double statusImageViewerInitialScaleFor({
  required Size imageSize,
  required Size viewportSize,
}) {
  if (!_isValidSize(imageSize) || !_isValidSize(viewportSize)) return 1;

  final widthScale = viewportSize.width / imageSize.width;
  final heightScale = viewportSize.height / imageSize.height;

  return statusImageViewerUsesWidthFitFor(
        imageSize: imageSize,
        viewportSize: viewportSize,
      )
      ? widthScale
      : widthScale < heightScale
      ? widthScale
      : heightScale;
}

/// Returns the target scale for a double-tap from the initial scale.
///
/// Uses the larger of the full-screen covering scale and 2.5x the initial
/// scale (clamped to the viewer's maximum scale) so portrait photos, phone
/// screenshots, and narrow long images all zoom noticeably.
@visibleForTesting
double statusImageViewerDoubleTapScaleFor({
  required Size imageSize,
  required Size viewportSize,
}) {
  if (!_isValidSize(imageSize) || !_isValidSize(viewportSize)) return 1;

  final initialScale = statusImageViewerInitialScaleFor(
    imageSize: imageSize,
    viewportSize: viewportSize,
  );
  final widthScale = viewportSize.width / imageSize.width;
  final heightScale = viewportSize.height / imageSize.height;
  final coveringScale = math.max(widthScale, heightScale);
  final maxScale = coveringScale * _maxScaleMultiplier;
  return math
      .max(coveringScale, initialScale * _minimumDoubleTapZoomFactor)
      .clamp(initialScale, maxScale);
}

/// Computes the clamped position that keeps [focalPoint] visually anchored when
/// zooming from [fromScale] to [toScale].
@visibleForTesting
Offset statusImageViewerZoomPositionFor({
  required Size imageSize,
  required Size viewportSize,
  required Alignment basePosition,
  required double fromScale,
  required double toScale,
  required Offset currentPosition,
  required Offset focalPoint,
}) {
  if (!_isValidSize(imageSize) ||
      !_isValidSize(viewportSize) ||
      fromScale <= 0 ||
      toScale <= 0) {
    return Offset.zero;
  }

  final anchor = Offset(
    (basePosition.x + 1) / 2 * viewportSize.width,
    (basePosition.y + 1) / 2 * viewportSize.height,
  );
  final scaleRatio = toScale / fromScale;
  final rawPosition =
      (focalPoint - anchor) * (1 - scaleRatio) + currentPosition * scaleRatio;

  return interactivePhotoClampPositionFor(
    position: rawPosition,
    imageSize: imageSize,
    viewportSize: viewportSize,
    basePosition: basePosition,
    scale: toScale,
  );
}

bool _isValidSize(Size size) {
  return size.width > 0 &&
      size.height > 0 &&
      size.width.isFinite &&
      size.height.isFinite;
}

Widget _buildRoundedHeroShuttle({
  required BuildContext toHeroContext,
  required double borderRadius,
}) {
  final toHero = toHeroContext.widget as Hero;
  return ClipRRect(
    borderRadius: BorderRadius.circular(borderRadius),
    child: toHero.child,
  );
}

class _StatusImageViewerClipper extends CustomClipper<RRect> {
  const new({required this.imageBounds, required this.borderRadius});

  final Rect imageBounds;
  final double borderRadius;

  @override
  RRect getClip(Size size) {
    return RRect.fromRectAndRadius(imageBounds, Radius.circular(borderRadius));
  }

  @override
  bool shouldReclip(_StatusImageViewerClipper oldClipper) {
    return imageBounds != oldClipper.imageBounds ||
        borderRadius != oldClipper.borderRadius;
  }
}

class _ImageViewerFailureIcon extends StatelessWidget {
  const new({this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: IconButton(
        tooltip: MaterialLocalizations.of(context)
            .refreshIndicatorSemanticLabel,
        color: AppColors.imageViewerForeground,
        onPressed: onTap,
        icon: Icon(
          Icons.broken_image_outlined,
          size: context.appSizing.scaled(40),
        ),
      ),
    );
  }
}
