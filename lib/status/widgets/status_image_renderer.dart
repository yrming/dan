import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dan/app/theme/theme.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:dan/status/widgets/status_photo.dart';
import 'package:dan/status/widgets/wechat_status_list_item.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:status_repository/status_repository.dart' as status_repository;

/// Renders a complete status card without changing the visible feed.
class StatusImageRenderer {
  /// Creates a renderer.
  ///
  /// [loadImage] allows deterministic image loading in tests.
  const new({this.loadImage = _loadNetworkImage});

  /// Loads a full-resolution image, failing rather than exporting a
  /// placeholder.
  final Future<ui.Image> Function(String url) loadImage;

  /// Export width in logical pixels; the PNG is three times this width.
  static const double width = 390;

  /// PNG resolution independent of the screen's pixel density.
  static const double pixelRatio = 3;

  /// Captures theme and text settings synchronously from [context] and returns
  /// a render callback that no longer depends on [context] staying mounted.
  Future<Uint8List> Function() prepare(
    BuildContext context, {
    required status_repository.Status status,
    bool showSource = false,
  }) {
    final theme = Theme.of(context);
    final defaultTextStyle = DefaultTextStyle.of(context).style;
    final backgroundColor = context.appColors.bgBase;
    final mediaQuery = MediaQuery.of(context).copyWith(
      size: const Size(width, 1),
      devicePixelRatio: pixelRatio,
      disableAnimations: true,
    );
    final direction = Directionality.of(context);
    final view = View.of(context);
    final name = status.author.name.isEmpty
        ? context.l10n.statusUnknownAuthor
        : status.author.name;
    final photoStyle = context.appStatusPhotoStyle;
    return () async {
      ui.Image? avatar;
      ui.Image? photo;
      try {
        final avatarUrl = status.author.avatarUrl?.trim();
        if (avatarUrl != null && avatarUrl.isNotEmpty) {
          avatar = await loadImage(avatarUrl);
        }
        if (status.photo case final statusPhoto?) {
          photo = await _loadPhotoWithFallback(statusPhoto.fallbackChain);
        }
        return await _renderPng(
          view,
          Theme(
            data: theme,
            child: DefaultTextStyle(
              style: defaultTextStyle,
              child: MediaQuery(
                data: mediaQuery,
                child: Directionality(
                  textDirection: direction,
                  child: Material(
                    color: backgroundColor,
                    child: StatusImageCard(
                      status: status,
                      authorName: name,
                      photoStyle: photoStyle,
                      avatar: avatar,
                      photo: photo,
                      showSource: showSource,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      } finally {
        avatar?.dispose();
        photo?.dispose();
      }
    };
  }

  /// Captures theme and text settings before loading assets and painting a PNG.
  Future<Uint8List> render(
    BuildContext context, {
    required status_repository.Status status,
    bool showSource = false,
  }) => prepare(context, status: status, showSource: showSource)();

  Future<ui.Image> _loadPhotoWithFallback(List<String> urls) async {
    Object? lastError;
    StackTrace? lastStackTrace;
    for (final url in urls) {
      try {
        return await loadImage(url);
      } on Object catch (error, stackTrace) {
        lastError = error;
        lastStackTrace = stackTrace;
        if (kDebugMode) {
          debugPrint('StatusImageRenderer failed to load $url: $error');
        }
      }
    }
    Error.throwWithStackTrace(
      lastError ?? StateError('No photo URL available to load.'),
      lastStackTrace ?? StackTrace.current,
    );
  }
}

/// A static export card with complete time and preloaded images.
class StatusImageCard extends StatelessWidget {
  /// Creates a static card from already decoded image assets.
  const new({
    required this.status,
    required this.authorName,
    required this.photoStyle,
    this.avatar,
    this.photo,
    this.showSource = false,
    super.key,
  });

  final status_repository.Status status;
  final String authorName;
  final StatusPhotoStyle photoStyle;
  final ui.Image? avatar;
  final ui.Image? photo;
  final bool showSource;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final avatarSize = context.appSizing.statusAvatarSize;
    final photoImage = photo;
    final photoBorderRadius = BorderRadius.circular(
      statusPhotoBorderRadiusFor(photoStyle),
    );

    return WeChatStatusListItem(
      status: status,
      authorName: authorName,
      onAuthorTap: null,
      onStatusTap: null,
      showAbsoluteTimestamp: true,
      showActionButton: false,
      showSource: showSource,
      avatar: avatar == null
          ? UserAvatar(imageUrl: null, size: avatarSize)
          : Container(
              width: avatarSize,
              height: avatarSize,
              foregroundDecoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: colors.divider, width: 0.5),
              ),
              child: ClipOval(
                child: RawImage(
                  image: avatar,
                  fit: BoxFit.cover,
                  filterQuality: FilterQuality.high,
                ),
              ),
            ),
      exportPhoto: photoImage == null
          ? null
          : Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: colors.groupedBackground,
                borderRadius: photoBorderRadius,
              ),
              foregroundDecoration: BoxDecoration(
                border: Border.all(color: colors.divider, width: 0.5),
                borderRadius: photoBorderRadius,
              ),
              child: AspectRatio(
                aspectRatio: photoImage.width / photoImage.height,
                child: RawImage(
                  image: photoImage,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.high,
                ),
              ),
            ),
    );
  }
}

Future<ui.Image> _loadNetworkImage(String url) async {
  final stream = CachedNetworkImageProvider(url)
      .resolve(ImageConfiguration.empty);
  final completer = Completer<ui.Image>();
  final listener = ImageStreamListener(
    (info, _) {
      if (!completer.isCompleted) completer.complete(info.image.clone());
      info.dispose();
    },
    onError: (error, stack) {
      if (!completer.isCompleted) completer.completeError(error, stack);
    },
  );
  stream.addListener(listener);
  try {
    return await completer.future.timeout(const Duration(seconds: 30));
  } finally {
    stream.removeListener(listener);
  }
}

Future<Uint8List> _renderPng(ui.FlutterView view, Widget child) async {
  final boundary = RenderRepaintBoundary();
  final pipeline = PipelineOwner();
  final focus = FocusManager();
  final owner = BuildOwner(focusManager: focus);
  final renderView = RenderView(
    view: view,
    configuration: const ViewConfiguration(
      logicalConstraints: BoxConstraints.tightFor(
        width: StatusImageRenderer.width,
        height: 1,
      ),
      physicalConstraints: BoxConstraints.tightFor(
        width: StatusImageRenderer.width,
        height: 1,
      ),
    ),
    child: RenderConstrainedOverflowBox(
      minWidth: StatusImageRenderer.width,
      maxWidth: StatusImageRenderer.width,
      minHeight: 0,
      maxHeight: double.infinity,
      alignment: Alignment.topLeft,
      child: boundary,
    ),
  );
  pipeline.rootNode = renderView;
  renderView.prepareInitialFrame();
  final adapter = RenderObjectToWidgetAdapter<RenderBox>(
    container: boundary,
    child: child,
  );
  final root = adapter.attachToRenderTree(owner);
  try {
    owner
      ..buildScope(root)
      ..finalizeTree();
    pipeline
      ..flushLayout()
      ..flushCompositingBits()
      ..flushPaint();
    final image = await boundary.toImage(
      pixelRatio: StatusImageRenderer.pixelRatio,
    );
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('Unable to encode status PNG.');
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
    }
  } finally {
    RenderObjectToWidgetAdapter<RenderBox>(container: boundary)
        .attachToRenderTree(owner, root);
    owner
      ..buildScope(root)
      ..finalizeTree();
    pipeline.rootNode = null;
    renderView.dispose();
    pipeline.dispose();
    focus.dispose();
  }
}
