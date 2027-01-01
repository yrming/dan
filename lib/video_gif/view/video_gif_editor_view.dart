import 'dart:async';

import 'package:dan/app/theme/theme.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:dan/status/status.dart';
import 'package:dan/video_gif/cubit/video_gif_editor_cubit.dart';
import 'package:dan/video_gif/widgets/video_gif_preview.dart';
import 'package:dan/video_gif/widgets/video_trim_timeline.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Builder hook allowing widget tests to supply a lightweight preview widget
/// instead of initializing a native video player surface.
typedef VideoGifPreviewBuilder = Widget Function(
  BuildContext context,
  VideoGifEditorState state,
);

/// Renders the video-to-GIF trimmer experience.
class VideoGifEditorView extends StatefulWidget {
  const new({this.previewBuilder, super.key});

  final VideoGifPreviewBuilder? previewBuilder;

  @override
  State<VideoGifEditorView> createState() => _VideoGifEditorViewState();
}

class _VideoGifEditorViewState extends State<VideoGifEditorView> {
  late final ValueNotifier<Duration> _playheadNotifier;

  @override
  void initState() {
    super.initState();
    _playheadNotifier = ValueNotifier<Duration>(
      context.read<VideoGifEditorCubit>().state.playhead,
    );
  }

  @override
  void dispose() {
    _playheadNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sizing = context.appSizing;
    final colors = context.appColors;
    final l10n = context.l10n;

    return BlocListener<VideoGifEditorCubit, VideoGifEditorState>(
      listenWhen: (previous, current) => previous.playhead != current.playhead,
      listener: (_, state) => _playheadNotifier.value = state.playhead,
      child: BlocConsumer<VideoGifEditorCubit, VideoGifEditorState>(
        listenWhen: (previous, current) =>
            previous.exportStatus != current.exportStatus,
        buildWhen: (previous, current) =>
            previous.status != current.status ||
            previous.videoInfo != current.videoInfo ||
            previous.start != current.start ||
            previous.end != current.end ||
            previous.isPlaying != current.isPlaying ||
            previous.isScrubbing != current.isScrubbing ||
            previous.thumbnailsBySlot != current.thumbnailsBySlot ||
            previous.thumbnailsLoading != current.thumbnailsLoading ||
            previous.exportStatus != current.exportStatus ||
            previous.generatedGif != current.generatedGif ||
            (current.isScrubbing && previous.playhead != current.playhead),
        listener: (context, state) {
          switch (state.exportStatus) {
            case VideoGifExportStatus.success:
              final gif = state.generatedGif;
              if (gif != null) {
                context.pop(
                  StatusComposerPhoto(path: gif.filePath, bytes: gif.bytes),
                );
              }
            case VideoGifExportStatus.sizeLimitExceeded:
              showAppToast(context, l10n.videoGifEditorSizeLimitFailure);
            case VideoGifExportStatus.failure:
              showAppToast(context, l10n.videoGifEditorExportFailure);
            case VideoGifExportStatus.idle || VideoGifExportStatus.exporting:
              break;
          }
        },
        builder: (context, state) {
          final isExporting = state.isExporting;
          return PopScope(
            canPop: !isExporting,
            child: Scaffold(
              key: const Key('video-gif-editor-page'),
              appBar: AppSubpageAppBar(
                title: l10n.videoGifEditorTitle,
                toolbarHeight: sizing.appBarToolbarHeight,
                showBottomDivider: false,
                automaticallyImplyLeading: false,
                leading: IconButton(
                  key: const Key('video-gif-editor-close'),
                  tooltip: l10n.videoGifEditorCloseLabel,
                  onPressed: isExporting ? null : () => context.pop(),
                  icon: const Icon(Icons.close),
                ),
                actions: [
                  FilledButton(
                    key: const Key('video-gif-editor-confirm'),
                    style: FilledButton.styleFrom(
                      minimumSize: Size(0, sizing.scaled(_confirmButtonHeight)),
                      fixedSize: Size(
                        _confirmButtonWidth,
                        sizing.scaled(_confirmButtonHeight),
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: state.canExport
                        ? () => unawaited(
                            context.read<VideoGifEditorCubit>().exportGif(),
                          )
                        : null,
                    child: Text(l10n.videoGifEditorConfirmLabel),
                  ),
                ],
              ),
              body: SafeArea(
                top: false,
                child: switch (state.status) {
                  VideoGifEditorStatus.initial ||
                  VideoGifEditorStatus.loading => Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: sizing.scaled(AppSpacing.sm),
                      children: [
                        const CircularProgressIndicator(strokeWidth: 2),
                        Text(
                          l10n.videoGifEditorLoadingLabel,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: colors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  VideoGifEditorStatus.failure => AppRetryView(
                    message: l10n.videoGifEditorLoadFailure,
                    onRetry: () =>
                        unawaited(context.read<VideoGifEditorCubit>().load()),
                  ),
                  VideoGifEditorStatus.ready => _ReadyEditorBody(
                    state: state,
                    playheadListenable: _playheadNotifier,
                    previewBuilder: widget.previewBuilder,
                  ),
                },
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ReadyEditorBody extends StatelessWidget {
  const new({
    required this.state,
    required this.playheadListenable,
    this.previewBuilder,
  });

  final VideoGifEditorState state;
  final ValueListenable<Duration> playheadListenable;
  final VideoGifPreviewBuilder? previewBuilder;

  @override
  Widget build(BuildContext context) {
    final sizing = context.appSizing;
    final colors = context.appColors;
    final l10n = context.l10n;
    final videoInfo = state.videoInfo!;
    final selectedSeconds = (state.selectedDuration.inMilliseconds / 1000.0)
        .toStringAsFixed(1);

    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              sizing.scaled(AppSpacing.md),
              sizing.scaled(AppSpacing.sm),
              sizing.scaled(AppSpacing.md),
              sizing.scaled(AppSpacing.md),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                previewBuilder?.call(context, state) ??
                    VideoGifPreview(
                      videoPath: videoInfo.path,
                      aspectRatio: videoInfo.aspectRatio,
                      start: state.start,
                      end: state.end,
                      playhead: state.playhead,
                      isPlaying: state.isPlaying,
                      isScrubbing: state.isScrubbing,
                      isExporting: state.isExporting,
                      onTogglePlayback: context
                          .read<VideoGifEditorCubit>()
                          .togglePlayback,
                      onPositionChanged: context
                          .read<VideoGifEditorCubit>()
                          .updatePlayhead,
                    ),
                if (state.isExporting)
                  Center(
                    child: DecoratedBox(
                      key: const Key('video-gif-editor-exporting-banner'),
                      decoration: BoxDecoration(
                        color: colors.toastBackground,
                        borderRadius: BorderRadius.circular(sizing.scaled(20)),
                      ),
                      child: Material(
                        type: MaterialType.transparency,
                        child: Padding(
                          padding: EdgeInsetsDirectional.fromSTEB(
                            sizing.scaled(AppSpacing.md),
                            0,
                            sizing.scaled(AppSpacing.xs),
                            0,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Padding(
                                padding: EdgeInsetsDirectional.symmetric(
                                  vertical: sizing.scaled(AppSpacing.sm),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  spacing: sizing.scaled(AppSpacing.xs),
                                  children: [
                                    SizedBox.square(
                                      dimension: sizing.scaled(16),
                                      child: CircularProgressIndicator(
                                        color: colors.toastForeground,
                                        strokeWidth: 2,
                                      ),
                                    ),
                                    Text(
                                      l10n.videoGifEditorExportingLabel,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                            color: colors.toastForeground,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              SizedBox(width: sizing.scaled(AppSpacing.sm)),
                              SizedBox(
                                width: 0.5,
                                height: sizing.scaled(14),
                                child: ColoredBox(
                                  color: colors.toastForeground.withValues(
                                    alpha: 0.28,
                                  ),
                                ),
                              ),
                              InkWell(
                                key: const Key(
                                  'video-gif-editor-cancel-export',
                                ),
                                borderRadius: BorderRadius.circular(
                                  sizing.scaled(16),
                                ),
                                onTap: () => context
                                    .read<VideoGifEditorCubit>()
                                    .cancelExport(),
                                child: Padding(
                                  padding: EdgeInsetsDirectional.symmetric(
                                    horizontal: sizing.scaled(AppSpacing.sm),
                                    vertical: sizing.scaled(AppSpacing.sm),
                                  ),
                                  child: Text(
                                    l10n.videoGifEditorCancelExportLabel,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          color: colors.toastForeground
                                              .withValues(alpha: 0.85),
                                          fontWeight: FontWeight.w500,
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
              ],
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.bgBase,
            border: Border(top: BorderSide(color: colors.divider, width: 0)),
          ),
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              sizing.scaled(AppSpacing.md),
              sizing.scaled(AppSpacing.sm),
              sizing.scaled(AppSpacing.md),
              sizing.scaled(AppSpacing.md),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: sizing.scaled(AppSpacing.sm),
              children: [
                Row(
                  children: [
                    Text(
                      '${_formatDuration(state.start)} – '
                      '${_formatDuration(state.end)}',
                      key: const Key('video-gif-editor-time-range'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const Spacer(),
                    Text(
                      l10n.videoGifEditorMaxDurationHint,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.textSecondary),
                    ),
                    SizedBox(width: sizing.scaled(AppSpacing.xs)),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.groupedBackground,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Padding(
                        padding: EdgeInsetsDirectional.symmetric(
                          horizontal: sizing.scaled(AppSpacing.xs),
                          vertical: sizing.scaled(AppSpacing.xxs),
                        ),
                        child: Text(
                          l10n.videoGifEditorSelectedDuration(selectedSeconds),
                          key: const Key('video-gif-editor-selected-duration'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: colors.wechatGreen,
                                fontWeight: FontWeight.w500,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
                      ),
                    ),
                  ],
                ),
                VideoTrimTimeline(
                  totalDuration: videoInfo.duration,
                  minSelectionDuration: state.minSelectionDuration,
                  maxSelectionDuration: state.maxSelectionDuration,
                  start: state.start,
                  end: state.end,
                  playhead: state.playhead,
                  playheadListenable: playheadListenable,
                  aspectRatio: videoInfo.aspectRatio,
                  thumbnailsBySlot: state.thumbnailsBySlot,
                  thumbnailsLoading: state.thumbnailsLoading,
                  enabled: !state.isExporting,
                  startHandleLabel: l10n.videoGifEditorTrimStartHandleLabel,
                  endHandleLabel: l10n.videoGifEditorTrimEndHandleLabel,
                  moveSelectionLabel: l10n.videoGifEditorMoveSelectionLabel,
                  loadingLabel: l10n.videoGifEditorLoadingLabel,
                  onVisibleSlotsChanged:
                      ({
                        required totalSlots,
                        required firstSlot,
                        required lastSlot,
                        required maxHeight,
                      }) => unawaited(
                        context
                            .read<VideoGifEditorCubit>()
                            .ensureThumbnailsLoaded(
                              totalSlots: totalSlots,
                              firstSlot: firstSlot,
                              lastSlot: lastSlot,
                              maxHeight: maxHeight,
                            ),
                      ),
                  onRangeChanged:
                      ({
                        required start,
                        required end,
                        required scrubPosition,
                        required isScrubbing,
                      }) => context.read<VideoGifEditorCubit>().updateRange(
                        start: start,
                        end: end,
                        scrubPosition: scrubPosition,
                        isScrubbing: isScrubbing,
                      ),
                  onScrubEnd: () =>
                      context.read<VideoGifEditorCubit>().finishScrubbing(),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

String _formatDuration(Duration duration) {
  final totalTenths = (duration.inMilliseconds / 100).round();
  final tenths = totalTenths % 10;
  final totalSeconds = totalTenths ~/ 10;
  final seconds = totalSeconds % 60;
  final minutes = totalSeconds ~/ 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return '$mm:$ss.$tenths';
}

const _confirmButtonWidth = 80.0;
const _confirmButtonHeight = 36.0;
