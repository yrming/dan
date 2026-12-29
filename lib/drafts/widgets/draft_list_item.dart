import 'package:dan/app/theme/theme.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:dan/status/status.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remixicon/remixicon.dart';
import 'package:status_repository/status_repository.dart';

/// Builds an [ImageProvider] for a locally stored draft attachment path.
typedef DraftPhotoProviderBuilder = ImageProvider<Object> Function(String path);

/// Displays one saved draft using the same layout and typography as a status.
class DraftListItem extends StatelessWidget {
  /// Creates a draft list item.
  const new({
    required this.draft,
    required this.authorName,
    required this.isDeleting,
    required this.onTap,
    required this.onActionTap,
    required this.photoProviderBuilder,
    this.avatarUrl,
    this.now,
    super.key,
  });

  /// Draft metadata to render.
  final StatusDraft draft;

  /// Display name of the active account.
  final String authorName;

  /// Avatar URL of the active account, if available.
  final String? avatarUrl;

  /// Whether this draft is currently being deleted.
  final bool isDeleting;

  /// Invoked when the user selects this draft to continue editing.
  final VoidCallback onTap;

  /// Invoked when the user taps the trailing `...` status action button.
  final VoidCallback onActionTap;

  /// Resolves an [ImageProvider] for a persisted attachment path.
  final DraftPhotoProviderBuilder photoProviderBuilder;

  /// Optional reference clock for deterministic timestamp formatting in tests.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final sizing = context.appSizing;
    final colors = context.appColors;
    final typography = context.appTypography;
    final trimmedContent = draft.content.trim();
    final photoPath = draft.photoPath;
    final updatedAt = draft.updatedAt;
    final timestampText = updatedAt == null
        ? ''
        : formatFanfouTimestamp(
            updatedAt.toIso8601String(),
            compactCalendarDate: true,
            now: now,
          );

    return Material(
      color: colors.bgBase,
      child: Semantics(
        button: true,
        child: InkWell(
          key: ValueKey('draft-item-${draft.id}'),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          onTap: isDeleting ? null : onTap,
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              sizing.scaled(AppSpacing.md),
              sizing.scaled(AppSpacing.sm),
              AppSpacing.md,
              sizing.scaled(AppSpacing.sm),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                UserAvatar(
                  imageUrl: avatarUrl,
                  semanticLabel: authorName,
                  size: sizing.statusAvatarSize,
                  borderColor: colors.divider,
                  borderWidth: 0.5,
                ),
                SizedBox(width: sizing.scaled(10)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(authorName, style: typography.statusAuthor),
                      if (trimmedContent.isNotEmpty) ...[
                        SizedBox(height: sizing.scaled(6)),
                        Text(trimmedContent, style: typography.statusBody),
                        SizedBox(height: sizing.scaled(6)),
                      ] else
                        SizedBox(height: sizing.scaled(10)),
                      if (photoPath != null) ...[
                        _DraftLocalPhoto(
                          photoPath: photoPath,
                          photoProviderBuilder: photoProviderBuilder,
                          style: context.appStatusPhotoStyle,
                          semanticLabel: trimmedContent.isNotEmpty
                              ? trimmedContent
                              : context.l10n.draftsPhotoOnlyLabel,
                        ),
                        SizedBox(height: sizing.scaled(10)),
                      ],
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              timestampText,
                              style: typography.statusHandle,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          SizedBox(width: sizing.scaled(AppSpacing.xs)),
                          StatusActionButton(
                            key: ValueKey('draft-actions-${draft.id}'),
                            onPressed: isDeleting ? null : onActionTap,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DraftLocalPhoto extends StatefulWidget {
  const new({
    required this.photoPath,
    required this.photoProviderBuilder,
    required this.style,
    required this.semanticLabel,
  });

  final String photoPath;
  final DraftPhotoProviderBuilder photoProviderBuilder;
  final StatusPhotoStyle style;
  final String semanticLabel;

  @override
  State<_DraftLocalPhoto> createState() => _DraftLocalPhotoState();
}

class _DraftLocalPhotoState extends State<_DraftLocalPhoto> {
  ImageStream? _imageStream;
  ImageStreamListener? _imageListener;
  Size? _imageSize;

  bool get _isGif => widget.photoPath.toLowerCase().endsWith('.gif');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveImage();
  }

  @override
  void didUpdateWidget(covariant _DraftLocalPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photoPath != widget.photoPath ||
        oldWidget.photoProviderBuilder != widget.photoProviderBuilder) {
      _imageSize = null;
      _resolveImage();
    }
  }

  int? _viewportCacheWidth(BuildContext context) {
    if (_isGif) return null;
    final width = MediaQuery.sizeOf(context).width;
    if (!width.isFinite || width <= 0) return null;
    final scaled = (width * MediaQuery.devicePixelRatioOf(context)).ceil();
    return scaled > 0 ? scaled : null;
  }

  void _resolveImage() {
    _removeImageListener();
    final provider = ResizeImage.resizeIfNeeded(
      _viewportCacheWidth(context),
      null,
      widget.photoProviderBuilder(widget.photoPath),
    );
    final stream = provider.resolve(createLocalImageConfiguration(context));
    final listener = ImageStreamListener((info, _) {
      final size = Size(
        info.image.width.toDouble(),
        info.image.height.toDouble(),
      );
      info.dispose();
      _removeImageListener();
      if (!mounted || _imageSize == size) return;
      setState(() => _imageSize = size);
    }, onError: (_, _) => _removeImageListener());
    _imageStream = stream;
    _imageListener = listener;
    stream.addListener(listener);
  }

  void _removeImageListener() {
    final listener = _imageListener;
    if (listener != null) _imageStream?.removeListener(listener);
    _imageStream = null;
    _imageListener = null;
  }

  @override
  void dispose() {
    _removeImageListener();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sourceSize = _imageSize ?? const Size(4, 3);
    final backgroundColor = context.appColors.groupedBackground;

    Widget imageBuilder(Size displaySize, BoxFit fit, Alignment alignment) {
      final cacheWidth = _isGif
          ? null
          : (displaySize.width * MediaQuery.devicePixelRatioOf(context)).ceil();
      final provider = ResizeImage.resizeIfNeeded(
        cacheWidth,
        null,
        widget.photoProviderBuilder(widget.photoPath),
      );
      return Semantics(
        image: true,
        label: widget.semanticLabel,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image(
              image: provider,
              width: displaySize.width,
              height: displaySize.height,
              fit: fit,
              alignment: alignment,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => Center(
                child: Icon(
                  RemixIcons.image_line,
                  size: context.appSizing.scaled(24),
                  color: context.appColors.textSecondary,
                ),
              ),
            ),
            if (_isGif)
              PositionedDirectional(
                bottom: 8,
                start: 8,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      child: Text(
                        context.l10n.statusComposerGifBadge,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    return switch (widget.style) {
      StatusPhotoStyle.wechat => WeChatStatusPhoto(
        sourceImageSize: sourceSize,
        backgroundColor: backgroundColor,
        imageBuilder: imageBuilder,
      ),
      StatusPhotoStyle.x => XStatusPhoto(
        sourceImageSize: sourceSize,
        backgroundColor: backgroundColor,
        imageBuilder: imageBuilder,
      ),
    };
  }
}
