import 'dart:async';
import 'dart:io';

import 'package:dan/app/theme/theme.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remixicon/remixicon.dart';
import 'package:video_player/video_player.dart';

/// Factory creating a [VideoPlayerController] for a local video file.
typedef VideoPlayerControllerFactory = VideoPlayerController Function(
  File file,
);

/// Builds the video rendering surface for an initialized
/// [VideoPlayerController].
typedef VideoPlayerSurfaceBuilder = Widget Function(
  VideoPlayerController controller,
);

Widget _defaultVideoSurfaceBuilder(VideoPlayerController controller) =>
    VideoPlayer(controller);

/// Loops a muted local video preview over `[start, end]` and scrubs smoothly
/// when the user drags the timeline.
class VideoGifPreview extends StatefulWidget {
  const new({
    required this.videoPath,
    required this.aspectRatio,
    required this.start,
    required this.end,
    required this.playhead,
    required this.isPlaying,
    required this.isScrubbing,
    required this.isExporting,
    required this.onTogglePlayback,
    required this.onPositionChanged,
    this.controllerFactory = VideoPlayerController.file,
    this.videoSurfaceBuilder = _defaultVideoSurfaceBuilder,
    super.key,
  });

  final String videoPath;
  final double aspectRatio;
  final Duration start;
  final Duration end;
  final Duration playhead;
  final bool isPlaying;
  final bool isScrubbing;
  final bool isExporting;
  final VoidCallback onTogglePlayback;
  final ValueChanged<Duration> onPositionChanged;
  final VideoPlayerControllerFactory controllerFactory;
  final VideoPlayerSurfaceBuilder videoSurfaceBuilder;

  @override
  State<VideoGifPreview> createState() => _VideoGifPreviewState();
}

class _VideoGifPreviewState extends State<VideoGifPreview> {
  VideoPlayerController? _controller;
  bool _initialized = false;
  bool _failed = false;
  bool _seeking = false;
  Duration? _pendingSeekTarget;
  bool _pendingPlayAfterSeek = false;

  @override
  void initState() {
    super.initState();
    unawaited(_initializeController());
  }

  @override
  void didUpdateWidget(covariant VideoGifPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoPath != widget.videoPath) {
      unawaited(_disposeAndReinitialize());
      return;
    }
    if (!_initialized || _controller == null) return;

    if (widget.isScrubbing) {
      if (_controller!.value.isPlaying) {
        unawaited(_controller!.pause());
      }
      if (oldWidget.playhead != widget.playhead || !oldWidget.isScrubbing) {
        _scheduleSeek(widget.playhead);
      }
      return;
    }

    if (oldWidget.isScrubbing && !widget.isScrubbing) {
      _scheduleSeek(widget.start, playAfterSeek: widget.isPlaying);
      return;
    }

    if (oldWidget.start != widget.start || oldWidget.end != widget.end) {
      final pos = _controller!.value.position;
      if (pos < widget.start || pos >= widget.end) {
        _scheduleSeek(widget.start, playAfterSeek: widget.isPlaying);
      }
    }

    if (oldWidget.isPlaying != widget.isPlaying) {
      if (widget.isPlaying) {
        final pos = _controller!.value.position;
        if (pos < widget.start || pos >= widget.end) {
          _scheduleSeek(widget.start, playAfterSeek: true);
        } else {
          unawaited(_controller!.play());
        }
      } else {
        unawaited(_controller!.pause());
      }
    }
  }

  Future<void> _disposeAndReinitialize() async {
    await _disposeController();
    if (!mounted) return;
    setState(() {
      _initialized = false;
      _failed = false;
    });
    await _initializeController();
  }

  int _initGeneration = 0;

  Future<void> _initializeController() async {
    final generation = ++_initGeneration;
    final controller = widget.controllerFactory(File(widget.videoPath));
    try {
      await controller.initialize();
      if (!mounted || generation != _initGeneration) {
        await controller.dispose();
        return;
      }
      await controller.setVolume(0);
      if (!mounted || generation != _initGeneration) {
        await controller.dispose();
        return;
      }
      await controller.seekTo(widget.start);
      if (!mounted || generation != _initGeneration) {
        await controller.dispose();
        return;
      }
      _controller = controller;
      controller.addListener(_handleControllerUpdate);
      setState(() => _initialized = true);
      if (widget.isPlaying && !widget.isScrubbing) {
        await controller.play();
      }
    } on Object {
      final isCurrent = generation == _initGeneration;
      if (identical(_controller, controller)) {
        _controller = null;
        controller.removeListener(_handleControllerUpdate);
      }
      try {
        await controller.dispose();
      } on Object {
        // Best-effort cleanup after initialization error.
      }
      if (mounted && isCurrent) {
        setState(() => _failed = true);
      }
    }
  }

  void _handleControllerUpdate() {
    final controller = _controller;
    if (controller == null || !_initialized || !mounted) return;
    if (widget.isScrubbing || _seeking) return;

    final value = controller.value;
    if (!value.isInitialized) return;
    final position = value.position;
    if (widget.isPlaying &&
        (value.isCompleted ||
            position >= widget.end ||
            position < widget.start - const Duration(milliseconds: 80))) {
      _scheduleSeek(widget.start, playAfterSeek: true);
      return;
    }
    if (value.isPlaying) {
      widget.onPositionChanged(position);
    }
  }

  void _scheduleSeek(Duration target, {bool playAfterSeek = false}) {
    _pendingSeekTarget = target;
    _pendingPlayAfterSeek = playAfterSeek;
    if (_seeking) return;
    unawaited(_drainSeekQueue());
  }

  Future<void> _drainSeekQueue() async {
    final controller = _controller;
    if (controller == null || !_initialized) return;
    _seeking = true;
    try {
      while (_pendingSeekTarget != null &&
          mounted &&
          identical(_controller, controller)) {
        final next = _pendingSeekTarget!;
        _pendingSeekTarget = null;
        await controller.seekTo(next);
      }
      final shouldPlay = _pendingPlayAfterSeek;
      _pendingPlayAfterSeek = false;
      if (_pendingSeekTarget == null &&
          mounted &&
          identical(_controller, controller) &&
          shouldPlay &&
          widget.isPlaying &&
          !widget.isScrubbing &&
          !widget.isExporting) {
        await controller.play();
      }
    } on Object {
      // Ignore seek/play errors if controller was disposed concurrently.
    } finally {
      _seeking = false;
      if (_pendingSeekTarget != null &&
          mounted &&
          identical(_controller, controller)) {
        unawaited(_drainSeekQueue());
      }
    }
  }

  Future<void> _disposeController() async {
    _initGeneration++;
    _pendingSeekTarget = null;
    _pendingPlayAfterSeek = false;
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_handleControllerUpdate);
      await controller.dispose();
    }
  }

  @override
  void dispose() {
    unawaited(_disposeController());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sizing = context.appSizing;
    final controller = _controller;
    final effectiveAspectRatio =
        _initialized && controller != null && controller.value.aspectRatio > 0
        ? controller.value.aspectRatio
        : widget.aspectRatio;

    return Center(
      child: AspectRatio(
        aspectRatio: effectiveAspectRatio,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: AppColors.imageViewerBackground,
            borderRadius: BorderRadius.circular(sizing.scaled(12)),
            border: Border.all(color: context.appColors.divider, width: 0.5),
          ),
          child: Semantics(
            button: true,
            enabled: !widget.isExporting && _initialized,
            label: widget.isPlaying
                ? context.l10n.videoGifEditorPauseLabel
                : context.l10n.videoGifEditorPlayLabel,
            child: GestureDetector(
              key: const Key('video-gif-preview-surface'),
              behavior: HitTestBehavior.opaque,
              onTap: widget.isExporting || !_initialized
                  ? null
                  : widget.onTogglePlayback,
              child: Stack(
                fit: StackFit.expand,
                alignment: Alignment.center,
                children: [
                  if (_initialized && controller != null)
                    widget.videoSurfaceBuilder(controller)
                  else if (_failed)
                    Center(
                      child: IconButton(
                        key: const Key('video-gif-preview-retry'),
                        tooltip: context.l10n.retryButtonLabel,
                        onPressed: widget.isExporting
                            ? null
                            : () => unawaited(_disposeAndReinitialize()),
                        icon: Icon(
                          RemixIcons.refresh_line,
                          size: sizing.scaled(32),
                          color: AppColors.imageViewerForeground.withValues(
                            alpha: 0.85,
                          ),
                        ),
                      ),
                    )
                  else
                    const Center(
                      child: CircularProgressIndicator(
                        color: AppColors.imageViewerForeground,
                        strokeWidth: 2,
                      ),
                    ),
                  if (_initialized)
                    IgnorePointer(
                      child: AnimatedOpacity(
                        opacity:
                            !widget.isPlaying &&
                                !widget.isScrubbing &&
                                !widget.isExporting
                            ? 1
                            : 0,
                        duration: Durations.short3,
                        curve: Easing.standard,
                        child: Center(
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              color: Colors.black54,
                              shape: BoxShape.circle,
                            ),
                            child: Padding(
                              padding: EdgeInsetsDirectional.all(
                                sizing.scaled(AppSpacing.sm),
                              ),
                              child: Icon(
                                RemixIcons.play_fill,
                                size: sizing.scaled(28),
                                color: AppColors.imageViewerForeground,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
