import 'dart:async';
import 'dart:math' as math;

import 'package:dan/app/theme/theme.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_gif_repository/video_gif_repository.dart';

/// Callback invoked whenever the selected clip range or scrub position changes.
typedef VideoTrimRangeCallback = void Function({
  required Duration start,
  required Duration end,
  required Duration scrubPosition,
  required bool isScrubbing,
});

/// Callback requesting high-resolution thumbnails for visible filmstrip slots.
typedef VideoTimelineVisibleSlotsCallback = void Function({
  required int totalSlots,
  required int firstSlot,
  required int lastSlot,
  required int maxHeight,
});

/// Video-editor style scrollable filmstrip with aspect-aware crisp thumbnails,
/// left/right trim handles, draggable selection window, and live playhead.
class VideoTrimTimeline extends StatefulWidget {
  const new({
    required this.totalDuration,
    required this.minSelectionDuration,
    required this.maxSelectionDuration,
    required this.start,
    required this.end,
    required this.playhead,
    required this.thumbnailsBySlot,
    required this.thumbnailsLoading,
    required this.enabled,
    required this.startHandleLabel,
    required this.endHandleLabel,
    required this.moveSelectionLabel,
    required this.onRangeChanged,
    required this.onScrubEnd,
    this.playheadListenable,
    this.aspectRatio = 16 / 9,
    this.loadingLabel = '',
    this.onVisibleSlotsChanged,
    super.key,
  });

  /// Maximum duration displayed inside the visible timeline viewport before
  /// horizontal scrolling activates. Videos up to 20s display in full view.
  static const visibleWindowDuration = Duration(seconds: 20);

  /// Visual width of each trim handle.
  static const handleWidth = 16.0;

  /// Filmstrip track height.
  static const trackHeight = 60.0;

  /// Computes a natural tile width matching the video's aspect ratio so frames
  /// preserve recognizable framing without extreme cropping.
  static double tileWidthForAspectRatio(double aspectRatio) {
    final safeRatio = aspectRatio.isFinite && aspectRatio > 0
        ? aspectRatio
        : 16 / 9;
    return (trackHeight * safeRatio).clamp(36.0, 68.0);
  }

  final Duration totalDuration;
  final Duration minSelectionDuration;
  final Duration maxSelectionDuration;
  final Duration start;
  final Duration end;
  final Duration playhead;
  final ValueListenable<Duration>? playheadListenable;
  final double aspectRatio;
  final Map<int, VideoTimelineThumbnail> thumbnailsBySlot;
  final bool thumbnailsLoading;
  final bool enabled;
  final String startHandleLabel;
  final String endHandleLabel;
  final String moveSelectionLabel;
  final String loadingLabel;
  final VideoTrimRangeCallback onRangeChanged;
  final VoidCallback onScrubEnd;
  final VideoTimelineVisibleSlotsCallback? onVisibleSlotsChanged;

  @override
  State<VideoTrimTimeline> createState() => _VideoTrimTimelineState();
}

class _VideoTrimTimelineState extends State<VideoTrimTimeline> {
  final ScrollController _scrollController = ScrollController();

  int _scrollMs = 0;
  double? _lastInnerWidth;
  bool _syncingScrollOffset = false;
  int _dragOriginStartMs = 0;
  int _dragOriginEndMs = 0;
  double _dragAccumPx = 0;
  bool _hitBoundaryDuringDrag = false;
  bool _scrollingFilmstrip = false;
  int _scrollRelStartMs = 0;
  int _scrollSpanMs = 0;

  (int, int, int, int)? _lastReportedSlotRequest;

  @override
  void didUpdateWidget(covariant VideoTrimTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.totalDuration != widget.totalDuration ||
        oldWidget.aspectRatio != widget.aspectRatio) {
      _lastReportedSlotRequest = null;
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _notifyVisibleSlotsIfNeeded({
    required int totalSlots,
    required int firstSlot,
    required int lastSlot,
    required int maxHeight,
  }) {
    final callback = widget.onVisibleSlotsChanged;
    if (callback == null || totalSlots <= 0) return;
    final request = (totalSlots, firstSlot, lastSlot, maxHeight);
    if (_lastReportedSlotRequest == request) return;
    _lastReportedSlotRequest = request;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      callback(
        totalSlots: totalSlots,
        firstSlot: firstSlot,
        lastSlot: lastSlot,
        maxHeight: maxHeight,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final totalMs = math.max(1, widget.totalDuration.inMilliseconds);
    final visibleMs = math.min(
      totalMs,
      VideoTrimTimeline.visibleWindowDuration.inMilliseconds,
    );
    final minSelMs = math.min(
      totalMs,
      math.max(1, widget.minSelectionDuration.inMilliseconds),
    );
    final maxSelMs = math.min(
      totalMs,
      math.max(minSelMs, widget.maxSelectionDuration.inMilliseconds),
    );
    final isScrollable = totalMs > visibleMs;
    final accentColor = Theme.of(context).colorScheme.primary;
    final colors = context.appColors;
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 3.0);
    final safeAspectRatio =
        widget.aspectRatio.isFinite && widget.aspectRatio > 0
        ? widget.aspectRatio
        : 16 / 9;

    return LayoutBuilder(
      builder: (context, constraints) {
        final outerWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        const handleW = VideoTrimTimeline.handleWidth;
        const trackH = VideoTrimTimeline.trackHeight;
        final innerWidth = math.max<double>(1, outerWidth - handleW * 2);
        final pxPerMs = innerWidth / visibleMs;
        final filmstripWidth = totalMs * pxPerMs;
        final maxScrollMs = math.max(0, totalMs - visibleMs);
        final scrollMs = isScrollable ? _scrollMs.clamp(0, maxScrollMs) : 0;

        if (isScrollable &&
            _lastInnerWidth != null &&
            (_lastInnerWidth! - innerWidth).abs() > 0.5) {
          final targetPixels = scrollMs * pxPerMs;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !_scrollController.hasClients) return;
            final clamped = targetPixels.clamp(
              0.0,
              _scrollController.position.maxScrollExtent,
            );
            _syncingScrollOffset = true;
            _scrollController.jumpTo(clamped);
            _syncingScrollOffset = false;
          });
        }
        _lastInnerWidth = innerWidth;

        final idealTileWidth = VideoTrimTimeline.tileWidthForAspectRatio(
          safeAspectRatio,
        );
        final slotCount = math.max(1, (filmstripWidth / idealTileWidth).ceil());
        final tileWidth = filmstripWidth / slotCount;
        final scrollPx = scrollMs * pxPerMs;
        final firstVisibleSlot = (scrollPx / tileWidth).floor().clamp(
          0,
          slotCount - 1,
        );
        final lastVisibleSlot = ((scrollPx + innerWidth) / tileWidth)
            .ceil()
            .clamp(firstVisibleSlot, slotCount - 1);

        // Decode at full physical Retina resolution for both tile height and
        // tile width so neither portrait nor landscape tiles upscale blurrily.
        final minHeightForHeight = (trackH * dpr).ceil();
        final minHeightForWidth = ((tileWidth * dpr) / safeAspectRatio).ceil();
        final targetMaxHeight = math
            .max(minHeightForHeight, minHeightForWidth)
            .clamp(160, 260);

        _notifyVisibleSlotsIfNeeded(
          totalSlots: slotCount,
          firstSlot: firstVisibleSlot,
          lastSlot: lastVisibleSlot,
          maxHeight: targetMaxHeight,
        );

        final startMs = widget.start.inMilliseconds;
        final endMs = widget.end.inMilliseconds;

        final relStartMs = (startMs - scrollMs).clamp(0, visibleMs);
        final relEndMs = (endMs - scrollMs).clamp(relStartMs, visibleMs);

        final leftEdgePx = handleW + relStartMs * pxPerMs;
        final rightEdgePx = handleW + relEndMs * pxPerMs;
        final selectionWidthPx = math.max<double>(0, rightEdgePx - leftEdgePx);

        Widget buildPlayheadIndicator(Duration currentPlayhead) {
          final relPlayheadMs = (currentPlayhead.inMilliseconds - scrollMs)
              .clamp(relStartMs, relEndMs);
          final playheadPx = handleW + relPlayheadMs * pxPerMs;
          return Positioned(
            left: (playheadPx - 1.5).clamp(
              leftEdgePx,
              math.max(leftEdgePx, rightEdgePx - 3),
            ),
            top: 3,
            bottom: 3,
            width: 3,
            child: IgnorePointer(
              child: DecoratedBox(
                key: const Key('video-trim-playhead'),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(1.5),
                  boxShadow: const [
                    BoxShadow(color: Colors.black54, blurRadius: 3),
                  ],
                ),
              ),
            ),
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              key: const Key('video-trim-timeline'),
              width: outerWidth,
              height: trackH,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // Lazily built aspect-aware filmstrip tiles.
                  Positioned.fill(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.groupedBackground,
                        ),
                        child: NotificationListener<ScrollNotification>(
                          onNotification: (notification) {
                            if (!widget.enabled ||
                                !isScrollable ||
                                _syncingScrollOffset) {
                              return false;
                            }
                            if (notification is ScrollStartNotification) {
                              _scrollingFilmstrip = true;
                              final currentScrollMs =
                                  (notification.metrics.pixels / pxPerMs)
                                      .round()
                                      .clamp(0, maxScrollMs);
                              _scrollRelStartMs = (startMs - currentScrollMs)
                                  .clamp(0, visibleMs);
                              _scrollSpanMs = (endMs - startMs).clamp(
                                minSelMs,
                                maxSelMs,
                              );
                            } else if (notification
                                is ScrollUpdateNotification) {
                              final nextScrollMs =
                                  (notification.metrics.pixels / pxPerMs)
                                      .round()
                                      .clamp(0, maxScrollMs);
                              if (nextScrollMs != _scrollMs) {
                                setState(() => _scrollMs = nextScrollMs);
                              }
                              if (_scrollingFilmstrip) {
                                final maxStart = math.max(
                                  0,
                                  totalMs - _scrollSpanMs,
                                );
                                final nextStart =
                                    (nextScrollMs + _scrollRelStartMs).clamp(
                                      0,
                                      maxStart,
                                    );
                                final nextEnd = (nextStart + _scrollSpanMs)
                                    .clamp(nextStart + minSelMs, totalMs);
                                widget.onRangeChanged(
                                  start: Duration(milliseconds: nextStart),
                                  end: Duration(milliseconds: nextEnd),
                                  scrubPosition: Duration(
                                    milliseconds: nextStart,
                                  ),
                                  isScrubbing: true,
                                );
                              }
                            } else if (notification is ScrollEndNotification) {
                              if (_scrollingFilmstrip) {
                                _scrollingFilmstrip = false;
                                widget.onScrubEnd();
                              }
                            }
                            return false;
                          },
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (widget.thumbnailsLoading &&
                                  widget.thumbnailsBySlot.length < slotCount)
                                AppShimmer(
                                  semanticLabel: widget.loadingLabel,
                                  child: const SizedBox.expand(
                                    child: ColoredBox(color: Colors.white),
                                  ),
                                ),
                              ListView.builder(
                                key: const Key('video-trim-filmstrip-scroll'),
                                controller: _scrollController,
                                scrollDirection: Axis.horizontal,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: handleW,
                                ),
                                physics: widget.enabled && isScrollable
                                    ? const ClampingScrollPhysics()
                                    : const NeverScrollableScrollPhysics(),
                                itemExtent: tileWidth,
                                itemCount: slotCount,
                                itemBuilder: (context, index) {
                                  final thumbnail =
                                      widget.thumbnailsBySlot[index];
                                  if (thumbnail == null) {
                                    return widget.thumbnailsLoading
                                        ? const SizedBox.expand()
                                        : ColoredBox(
                                            color: colors.groupedBackground,
                                          );
                                  }
                                  return Image.memory(
                                    thumbnail.bytes,
                                    fit: BoxFit.cover,
                                    gaplessPlayback: true,
                                    excludeFromSemantics: true,
                                    errorBuilder: (_, _, _) => ColoredBox(
                                      color: colors.groupedBackground,
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Left unselected dim mask.
                  if (leftEdgePx > 0)
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: leftEdgePx.clamp(0.0, outerWidth),
                      child: IgnorePointer(
                        child: ClipRRect(
                          borderRadius: const BorderRadius.horizontal(
                            left: Radius.circular(8),
                          ),
                          child: ColoredBox(
                            color: Colors.black.withValues(alpha: 0.6),
                          ),
                        ),
                      ),
                    ),

                  // Right unselected dim mask.
                  if (rightEdgePx < outerWidth)
                    Positioned(
                      left: rightEdgePx.clamp(0.0, outerWidth),
                      top: 0,
                      bottom: 0,
                      right: 0,
                      child: IgnorePointer(
                        child: ClipRRect(
                          borderRadius: const BorderRadius.horizontal(
                            right: Radius.circular(8),
                          ),
                          child: ColoredBox(
                            color: Colors.black.withValues(alpha: 0.6),
                          ),
                        ),
                      ),
                    ),

                  // Top & bottom accent selection rails + draggable center box.
                  Positioned(
                    left: leftEdgePx,
                    top: 0,
                    bottom: 0,
                    width: selectionWidthPx,
                    child: Semantics(
                      label: widget.moveSelectionLabel,
                      child: GestureDetector(
                        key: const Key('video-trim-selection-body'),
                        behavior: HitTestBehavior.translucent,
                        onHorizontalDragStart: widget.enabled
                            ? (_) {
                                _dragOriginStartMs = startMs;
                                _dragOriginEndMs = endMs;
                                _dragAccumPx = 0;
                                _hitBoundaryDuringDrag = false;
                              }
                            : null,
                        onHorizontalDragUpdate: widget.enabled
                            ? (details) {
                                _dragAccumPx += details.delta.dx;
                                final span =
                                    _dragOriginEndMs - _dragOriginStartMs;
                                final deltaMs = (_dragAccumPx / pxPerMs)
                                    .round();
                                final minAllowedStart = scrollMs;
                                final maxAllowedStart = math.max(
                                  scrollMs,
                                  scrollMs + visibleMs - span,
                                );
                                final nextStart = (_dragOriginStartMs + deltaMs)
                                    .clamp(minAllowedStart, maxAllowedStart);
                                final nextEnd = nextStart + span;
                                widget.onRangeChanged(
                                  start: Duration(milliseconds: nextStart),
                                  end: Duration(milliseconds: nextEnd),
                                  scrubPosition: Duration(
                                    milliseconds: nextStart,
                                  ),
                                  isScrubbing: true,
                                );
                              }
                            : null,
                        onHorizontalDragEnd: widget.enabled
                            ? (_) => widget.onScrubEnd()
                            : null,
                        onHorizontalDragCancel: widget.enabled
                            ? widget.onScrubEnd
                            : null,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.symmetric(
                              horizontal: BorderSide(
                                color: accentColor,
                                width: 3,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Live playhead vertical indicator.
                  if (widget.playheadListenable case final listenable?)
                    ValueListenableBuilder<Duration>(
                      valueListenable: listenable,
                      builder: (_, playhead, _) =>
                          buildPlayheadIndicator(playhead),
                    )
                  else
                    buildPlayheadIndicator(widget.playhead),

                  // Left trim handle (outward-biased hit target; exact grip
                  // sits flush at [leftEdgePx - handleW, leftEdgePx]).
                  Positioned(
                    left: leftEdgePx - handleW - 14,
                    top: 0,
                    bottom: 0,
                    width: handleW + 22,
                    child: Semantics(
                      label: widget.startHandleLabel,
                      child: GestureDetector(
                        key: const Key('video-trim-start-handle'),
                        behavior: HitTestBehavior.opaque,
                        onHorizontalDragStart: widget.enabled
                            ? (_) {
                                _dragOriginStartMs = startMs;
                                _dragOriginEndMs = endMs;
                                _dragAccumPx = 0;
                                _hitBoundaryDuringDrag = false;
                              }
                            : null,
                        onHorizontalDragUpdate: widget.enabled
                            ? (details) {
                                _dragAccumPx += details.delta.dx;
                                final deltaMs = (_dragAccumPx / pxPerMs)
                                    .round();
                                final lowerBound = math.max(
                                  scrollMs,
                                  _dragOriginEndMs - maxSelMs,
                                );
                                final upperBound = _dragOriginEndMs - minSelMs;
                                final rawStart = _dragOriginStartMs + deltaMs;
                                final nextStart = rawStart.clamp(
                                  lowerBound,
                                  upperBound,
                                );
                                _triggerHapticAtLimit(
                                  atLimit:
                                      rawStart <= lowerBound ||
                                      rawStart >= upperBound,
                                );
                                widget.onRangeChanged(
                                  start: Duration(milliseconds: nextStart),
                                  end: Duration(milliseconds: _dragOriginEndMs),
                                  scrubPosition: Duration(
                                    milliseconds: nextStart,
                                  ),
                                  isScrubbing: true,
                                );
                              }
                            : null,
                        onHorizontalDragEnd: widget.enabled
                            ? (_) => widget.onScrubEnd()
                            : null,
                        onHorizontalDragCancel: widget.enabled
                            ? widget.onScrubEnd
                            : null,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: _TrimHandleGrip(
                              color: accentColor,
                              isStart: true,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Right trim handle (outward-biased hit target; exact grip
                  // sits flush at [rightEdgePx, rightEdgePx + handleW]).
                  Positioned(
                    left: rightEdgePx - 8,
                    top: 0,
                    bottom: 0,
                    width: handleW + 22,
                    child: Semantics(
                      label: widget.endHandleLabel,
                      child: GestureDetector(
                        key: const Key('video-trim-end-handle'),
                        behavior: HitTestBehavior.opaque,
                        onHorizontalDragStart: widget.enabled
                            ? (_) {
                                _dragOriginStartMs = startMs;
                                _dragOriginEndMs = endMs;
                                _dragAccumPx = 0;
                                _hitBoundaryDuringDrag = false;
                              }
                            : null,
                        onHorizontalDragUpdate: widget.enabled
                            ? (details) {
                                _dragAccumPx += details.delta.dx;
                                final deltaMs = (_dragAccumPx / pxPerMs)
                                    .round();
                                final lowerBound =
                                    _dragOriginStartMs + minSelMs;
                                final upperBound = math.min(
                                  scrollMs + visibleMs,
                                  _dragOriginStartMs + maxSelMs,
                                );
                                final rawEnd = _dragOriginEndMs + deltaMs;
                                final nextEnd = rawEnd.clamp(
                                  lowerBound,
                                  upperBound,
                                );
                                _triggerHapticAtLimit(
                                  atLimit:
                                      rawEnd <= lowerBound ||
                                      rawEnd >= upperBound,
                                );
                                widget.onRangeChanged(
                                  start: Duration(
                                    milliseconds: _dragOriginStartMs,
                                  ),
                                  end: Duration(milliseconds: nextEnd),
                                  scrubPosition: Duration(
                                    milliseconds: nextEnd,
                                  ),
                                  isScrubbing: true,
                                );
                              }
                            : null,
                        onHorizontalDragEnd: widget.enabled
                            ? (_) => widget.onScrubEnd()
                            : null,
                        onHorizontalDragCancel: widget.enabled
                            ? widget.onScrubEnd
                            : null,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: _TrimHandleGrip(
                              color: accentColor,
                              isStart: false,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Row(
              spacing: AppSpacing.xs,
              children: [
                Text(
                  _formatTimelineBound(
                    isScrollable
                        ? Duration(milliseconds: scrollMs)
                        : Duration.zero,
                  ),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: colors.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (isScrollable)
                  Expanded(
                    child: _TimelineOverviewBar(
                      totalMs: totalMs,
                      visibleMs: visibleMs,
                      scrollMs: scrollMs,
                      startMs: startMs,
                      endMs: endMs,
                      accentColor: accentColor,
                    ),
                  )
                else
                  const Spacer(),
                Text(
                  _formatTimelineBound(widget.totalDuration),
                  key: const Key('video-trim-total-duration'),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: colors.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  void _triggerHapticAtLimit({required bool atLimit}) {
    if (atLimit && !_hitBoundaryDuringDrag) {
      _hitBoundaryDuringDrag = true;
      unawaited(HapticFeedback.selectionClick());
    } else if (!atLimit) {
      _hitBoundaryDuringDrag = false;
    }
  }
}

String _formatTimelineBound(Duration duration) {
  final totalSeconds = (duration.inMilliseconds / 1000).round();
  final seconds = totalSeconds % 60;
  final minutes = totalSeconds ~/ 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return '$mm:$ss';
}

class _TrimHandleGrip extends StatelessWidget {
  const new({required this.color, required this.isStart});

  final Color color;
  final bool isStart;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: VideoTrimTimeline.handleWidth,
      height: VideoTrimTimeline.trackHeight,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.horizontal(
          left: isStart ? const Radius.circular(8) : Radius.zero,
          right: isStart ? Radius.zero : const Radius.circular(8),
        ),
      ),
      alignment: Alignment.center,
      child: Container(
        width: 2.5,
        height: 22,
        decoration: BoxDecoration(
          color: AppColors.wechatGreenForeground,
          borderRadius: BorderRadius.circular(1.5),
        ),
      ),
    );
  }
}

class _TimelineOverviewBar extends StatelessWidget {
  const new({
    required this.totalMs,
    required this.visibleMs,
    required this.scrollMs,
    required this.startMs,
    required this.endMs,
    required this.accentColor,
  });

  final int totalMs;
  final int visibleMs;
  final int scrollMs;
  final int startMs;
  final int endMs;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final windowLeft = (scrollMs / totalMs) * width;
        final windowWidth = math.max<double>(12, (visibleMs / totalMs) * width);
        final selLeft = (startMs / totalMs) * width;
        final selWidth = math.max<double>(
          6,
          ((endMs - startMs) / totalMs) * width,
        );

        return SizedBox(
          key: const Key('video-trim-overview-bar'),
          height: 4,
          width: width,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: Stack(
              children: [
                Positioned.fill(
                  child: ColoredBox(color: colors.groupedBackground),
                ),
                Positioned(
                  left: windowLeft.clamp(
                    0.0,
                    math.max<double>(0, width - windowWidth),
                  ),
                  top: 0,
                  bottom: 0,
                  width: windowWidth.clamp(0.0, width),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.divider,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Positioned(
                  left: selLeft.clamp(
                    0.0,
                    math.max<double>(0, width - selWidth),
                  ),
                  top: 0,
                  bottom: 0,
                  width: selWidth.clamp(0.0, width),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: accentColor,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
