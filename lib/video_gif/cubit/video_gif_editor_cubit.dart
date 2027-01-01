import 'dart:async';
import 'dart:math' as math;

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:video_gif_repository/video_gif_repository.dart';

part 'video_gif_editor_state.dart';

/// Coordinates loading a video, trimming a <= 5s range, lazily decoding crisp
/// filmstrip thumbnails, and exporting a GIF.
class VideoGifEditorCubit extends Cubit<VideoGifEditorState> {
  /// Creates a video GIF editor cubit.
  factory({
    required VideoGifRepository videoGifRepository,
    required String videoPath,
  }) => VideoGifEditorCubit._(videoGifRepository, videoPath);

  new _(this._videoGifRepository, this._videoPath)
    : super(VideoGifEditorState());

  static const _thumbnailBufferSlots = 4;
  static const _thumbnailRetainMarginSlots = 12;

  final VideoGifRepository _videoGifRepository;
  final String _videoPath;
  final Set<int> _inFlightSlots = <int>{};
  int _thumbnailGeneration = 0;
  int _activeThumbnailRequestId = 0;
  int _exportGeneration = 0;

  @override
  Future<void> close() {
    _exportGeneration++;
    return super.close();
  }

  /// Loads video metadata and initializes the default <= 5s selection range.
  Future<void> load() async {
    if (state.status == VideoGifEditorStatus.loading || state.isExporting) {
      return;
    }
    _thumbnailGeneration++;
    _inFlightSlots.clear();
    emit(
      state.copyWith(
        status: VideoGifEditorStatus.loading,
        exportStatus: VideoGifExportStatus.idle,
        thumbnailsBySlot: const {},
        thumbnailSlotCount: 0,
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
          thumbnailsBySlot: const {},
          thumbnailSlotCount: 0,
          thumbnailsLoading: false,
          start: Duration.zero,
          end: initialEnd,
          playhead: Duration.zero,
          isPlaying: true,
          isScrubbing: false,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed) return;
      addError(error, stackTrace);
      emit(state.copyWith(status: VideoGifEditorStatus.failure));
    }
  }

  /// Lazily decodes high-resolution filmstrip thumbnails for the currently
  /// visible `[firstSlot, lastSlot]` range (plus a small buffer on each side).
  Future<void> ensureThumbnailsLoaded({
    required int totalSlots,
    required int firstSlot,
    required int lastSlot,
    required int maxHeight,
  }) async {
    final info = state.videoInfo;
    if (info == null ||
        totalSlots <= 0 ||
        state.status != VideoGifEditorStatus.ready) {
      return;
    }

    var currentMap = state.thumbnailsBySlot;
    if (state.thumbnailSlotCount != totalSlots) {
      _thumbnailGeneration++;
      _inFlightSlots.clear();
      currentMap = const {};
      emit(
        state.copyWith(
          thumbnailsBySlot: const {},
          thumbnailSlotCount: totalSlots,
          thumbnailsLoading: false,
        ),
      );
    }

    final startIndex = math.max(0, firstSlot - _thumbnailBufferSlots);
    final endIndex = math.min(totalSlots - 1, lastSlot + _thumbnailBufferSlots);
    final retainStart = math.max(0, firstSlot - _thumbnailRetainMarginSlots);
    final retainEnd = math.min(
      totalSlots - 1,
      lastSlot + _thumbnailRetainMarginSlots,
    );
    final allUncached = <int>[];
    var hasNewUncachedSlot = false;
    for (var slot = startIndex; slot <= endIndex; slot++) {
      if (!currentMap.containsKey(slot)) {
        allUncached.add(slot);
        if (!_inFlightSlots.contains(slot)) {
          hasNewUncachedSlot = true;
        }
      }
    }
    if (!hasNewUncachedSlot) {
      if (currentMap.keys.any(
        (slot) => slot < retainStart || slot > retainEnd,
      )) {
        final pruned = <int, VideoTimelineThumbnail>{
          for (final entry in currentMap.entries)
            if (entry.key >= retainStart && entry.key <= retainEnd)
              entry.key: entry.value,
        };
        emit(state.copyWith(thumbnailsBySlot: pruned));
      }
      return;
    }

    // Native thumbnail extraction cancels superseded batches (latest-wins), so
    // request every uncached visible slot and track only the latest request.
    final generation = _thumbnailGeneration;
    final requestId = ++_activeThumbnailRequestId;
    _inFlightSlots
      ..clear()
      ..addAll(allUncached);
    emit(state.copyWith(thumbnailsLoading: true));

    final durationMs = info.duration.inMilliseconds;
    final slotByTimestampMs = <int, List<int>>{};
    final timestamps = <Duration>[];
    for (final slot in allUncached) {
      final tsMs = ((slot + 0.5) / totalSlots * durationMs)
          .round()
          .clamp(0, math.max(0, durationMs - 1))
          .toInt();
      timestamps.add(Duration(milliseconds: tsMs));
      slotByTimestampMs.putIfAbsent(tsMs, () => <int>[]).add(slot);
    }

    try {
      final fetched = await _videoGifRepository.loadThumbnailsAtTimestamps(
        videoPath: info.path,
        timestamps: timestamps,
        maxHeight: maxHeight,
      );
      if (isClosed || generation != _thumbnailGeneration) return;

      final isLatestRequest = requestId == _activeThumbnailRequestId;
      final merged = isLatestRequest
          ? <int, VideoTimelineThumbnail>{
              for (final entry in state.thumbnailsBySlot.entries)
                if (entry.key >= retainStart && entry.key <= retainEnd)
                  entry.key: entry.value,
            }
          : Map<int, VideoTimelineThumbnail>.from(state.thumbnailsBySlot);
      for (final thumbnail in fetched) {
        final matchingSlots =
            slotByTimestampMs[thumbnail.timestamp.inMilliseconds];
        if (matchingSlots != null && matchingSlots.isNotEmpty) {
          for (final slot in matchingSlots) {
            if (!isLatestRequest ||
                (slot >= retainStart && slot <= retainEnd)) {
              merged[slot] = thumbnail;
            }
          }
        }
      }
      if (isLatestRequest) {
        _inFlightSlots.clear();
      }
      emit(
        state.copyWith(
          thumbnailsBySlot: merged,
          thumbnailsLoading: !isLatestRequest && state.thumbnailsLoading,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed || generation != _thumbnailGeneration) return;
      if (requestId != _activeThumbnailRequestId) return;
      _inFlightSlots.clear();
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

  /// Cancels an active GIF export and returns the editor to the ready state.
  void cancelExport() {
    if (!state.isExporting) return;
    _exportGeneration++;
    emit(
      state.copyWith(exportStatus: VideoGifExportStatus.idle, isPlaying: true),
    );
  }

  /// Encodes the selected video range into an animated GIF within Fanfou's
  /// size limit.
  Future<void> exportGif() async {
    final info = state.videoInfo;
    if (!state.canExport || info == null) return;
    final generation = ++_exportGeneration;
    bool isCurrent() => !isClosed && generation == _exportGeneration;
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
        isCancelled: () => !isCurrent(),
      );
      if (!isCurrent()) return;
      emit(
        state.copyWith(
          exportStatus: VideoGifExportStatus.success,
          generatedGif: result,
        ),
      );
    } on VideoGifSizeLimitExceededFailure catch (error, stackTrace) {
      if (!isCurrent()) return;
      addError(error, stackTrace);
      emit(
        state.copyWith(exportStatus: VideoGifExportStatus.sizeLimitExceeded),
      );
    } on Object catch (error, stackTrace) {
      if (!isCurrent()) return;
      addError(error, stackTrace);
      emit(state.copyWith(exportStatus: VideoGifExportStatus.failure));
    }
  }
}
