import 'dart:async';
import 'dart:math' as math;

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:video_gif_repository/video_gif_repository.dart';

part 'video_gif_editor_state.dart';

/// Coordinates loading a video, trimming a <= 5s range, and exporting a GIF.
class VideoGifEditorCubit extends Cubit<VideoGifEditorState> {
  /// Creates a video GIF editor cubit.
  factory({
    required VideoGifRepository videoGifRepository,
    required String videoPath,
  }) => VideoGifEditorCubit._(videoGifRepository, videoPath);

  new _(this._videoGifRepository, this._videoPath)
    : super(VideoGifEditorState());

  final VideoGifRepository _videoGifRepository;
  final String _videoPath;

  /// Loads video metadata and asynchronously populates timeline thumbnails.
  Future<void> load() async {
    if (state.status == VideoGifEditorStatus.loading || state.isExporting) {
      return;
    }
    emit(
      state.copyWith(
        status: VideoGifEditorStatus.loading,
        exportStatus: VideoGifExportStatus.idle,
        thumbnails: const [],
        thumbnailsLoading: false,
      ),
    );
    try {
      final info = await _videoGifRepository.loadVideoInfo(_videoPath);
      if (isClosed) return;
      final initialEnd = info.duration < VideoGifRepository.maxSegmentDuration
          ? info.duration
          : VideoGifRepository.maxSegmentDuration;
      emit(
        state.copyWith(
          status: VideoGifEditorStatus.ready,
          videoInfo: info,
          thumbnailsLoading: true,
          start: Duration.zero,
          end: initialEnd,
          playhead: Duration.zero,
          isPlaying: true,
          isScrubbing: false,
        ),
      );
      unawaited(_loadThumbnails(info));
    } on Object catch (error, stackTrace) {
      if (isClosed) return;
      addError(error, stackTrace);
      emit(state.copyWith(status: VideoGifEditorStatus.failure));
    }
  }

  Future<void> _loadThumbnails(VideoClipInfo info) async {
    final durationSec = info.duration.inMilliseconds / 1000.0;
    final thumbnailCount = math.max(
      8,
      math.min(36, (durationSec * 1.2).ceil()),
    );
    try {
      final thumbnails = await _videoGifRepository.loadThumbnails(
        videoPath: info.path,
        duration: info.duration,
        count: thumbnailCount,
      );
      if (isClosed) return;
      emit(state.copyWith(thumbnails: thumbnails, thumbnailsLoading: false));
    } on Object catch (error, stackTrace) {
      if (isClosed) return;
      addError(error, stackTrace);
      emit(state.copyWith(thumbnailsLoading: false));
    }
  }

  /// Updates the selected trim range, enforcing `[min, max]` duration bounds.
  void updateRange({
    required Duration start,
    required Duration end,
    Duration? scrubPosition,
    bool isScrubbing = false,
  }) {
    final info = state.videoInfo;
    if (info == null || state.isExporting) return;

    final totalMs = info.duration.inMilliseconds;
    final minMs = state.minSelectionDuration.inMilliseconds;
    final maxMs = state.maxSelectionDuration.inMilliseconds;

    var startMs = start.inMilliseconds
        .clamp(0, math.max(0, totalMs - minMs))
        .toInt();
    var endMs = end.inMilliseconds
        .clamp(
          math.min(totalMs, startMs + minMs),
          math.min(totalMs, startMs + maxMs),
        )
        .toInt();
    if (endMs - startMs < minMs) {
      startMs = math.max(0, endMs - minMs);
    }
    if (endMs - startMs > maxMs) {
      endMs = startMs + maxMs;
    }

    final clampedStart = Duration(milliseconds: startMs);
    final clampedEnd = Duration(milliseconds: endMs);
    final rawPlayheadMs = (scrubPosition ?? clampedStart).inMilliseconds;
    final clampedPlayhead = Duration(
      milliseconds: rawPlayheadMs.clamp(startMs, endMs),
    );

    emit(
      state.copyWith(
        start: clampedStart,
        end: clampedEnd,
        playhead: clampedPlayhead,
        isScrubbing: isScrubbing,
        isPlaying: !isScrubbing && state.isPlaying,
        exportStatus:
            state.exportStatus == VideoGifExportStatus.failure ||
                state.exportStatus == VideoGifExportStatus.sizeLimitExceeded
            ? VideoGifExportStatus.idle
            : state.exportStatus,
      ),
    );
  }

  /// Ends an active trim/scroll scrub and optionally resumes looping preview.
  void finishScrubbing({bool resumePlayback = true}) {
    if (state.videoInfo == null || state.isExporting) return;
    emit(
      state.copyWith(
        isScrubbing: false,
        isPlaying: resumePlayback,
        playhead: state.start,
      ),
    );
  }

  /// Updates the visible playhead during looping playback.
  void updatePlayhead(Duration position) {
    if (state.videoInfo == null || state.isScrubbing || state.isExporting) {
      return;
    }
    final clampedMs = position.inMilliseconds.clamp(
      state.start.inMilliseconds,
      state.end.inMilliseconds,
    );
    final clamped = Duration(milliseconds: clampedMs);
    if (clamped == state.playhead) return;
    emit(state.copyWith(playhead: clamped));
  }

  /// Toggles preview playback between playing and paused.
  void togglePlayback() {
    if (state.status != VideoGifEditorStatus.ready ||
        state.isExporting ||
        state.isScrubbing) {
      return;
    }
    emit(state.copyWith(isPlaying: !state.isPlaying));
  }

  /// Encodes the selected video range into an animated GIF within Fanfou's
  /// size limit.
  Future<void> exportGif() async {
    final info = state.videoInfo;
    if (!state.canExport || info == null) return;
    emit(
      state.copyWith(
        exportStatus: VideoGifExportStatus.exporting,
        isPlaying: false,
        isScrubbing: false,
      ),
    );
    try {
      final result = await _videoGifRepository.generateGif(
        videoInfo: info,
        start: state.start,
        end: state.end,
      );
      if (isClosed) return;
      emit(
        state.copyWith(
          exportStatus: VideoGifExportStatus.success,
          generatedGif: result,
        ),
      );
    } on VideoGifSizeLimitExceededFailure catch (error, stackTrace) {
      if (isClosed) return;
      addError(error, stackTrace);
      emit(
        state.copyWith(exportStatus: VideoGifExportStatus.sizeLimitExceeded),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed) return;
      addError(error, stackTrace);
      emit(state.copyWith(exportStatus: VideoGifExportStatus.failure));
    }
  }
}
