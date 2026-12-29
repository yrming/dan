part of 'video_gif_editor_cubit.dart';

/// Loading lifecycle for video metadata.
enum VideoGifEditorStatus { initial, loading, ready, failure }

/// Lifecycle of GIF generation from the selected video range.
enum VideoGifExportStatus {
  idle,
  exporting,
  success,
  failure,
  sizeLimitExceeded,
}

/// Immutable state for the video-to-GIF trimmer editor.
final class VideoGifEditorState extends Equatable {
  /// Creates a video GIF editor state.
  new({
    this.status = VideoGifEditorStatus.initial,
    this.exportStatus = VideoGifExportStatus.idle,
    this.videoInfo,
    Map<int, VideoTimelineThumbnail> thumbnailsBySlot = const {},
    this.thumbnailSlotCount = 0,
    this.thumbnailsLoading = false,
    this.start = Duration.zero,
    this.end = Duration.zero,
    this.playhead = Duration.zero,
    this.isPlaying = false,
    this.isScrubbing = false,
    this.generatedGif,
  }) : thumbnailsBySlot = Map<int, VideoTimelineThumbnail>.unmodifiable(
         thumbnailsBySlot,
       );

  /// Video loading status.
  final VideoGifEditorStatus status;

  /// GIF export status.
  final VideoGifExportStatus exportStatus;

  /// Loaded metadata for the source video.
  final VideoClipInfo? videoInfo;

  /// Extracted filmstrip thumbnails keyed by their timeline slot index.
  final Map<int, VideoTimelineThumbnail> thumbnailsBySlot;

  /// Total number of filmstrip slots corresponding to [thumbnailsBySlot].
  final int thumbnailSlotCount;

  /// Whether any visible filmstrip thumbnail request is in flight.
  final bool thumbnailsLoading;

  /// Start timestamp of the selected clip.
  final Duration start;

  /// End timestamp of the selected clip.
  final Duration end;

  /// Current preview playhead or scrub position.
  final Duration playhead;

  /// Whether the preview player should loop playback.
  final bool isPlaying;

  /// Whether the user is actively dragging a trim handle or scrolling.
  final bool isScrubbing;

  /// Final generated GIF when [exportStatus] is [VideoGifExportStatus.success].
  final VideoGifResult? generatedGif;

  /// Selected segment duration.
  Duration get selectedDuration => end > start ? end - start : Duration.zero;

  /// Effective maximum selectable segment length for the loaded video.
  Duration get maxSelectionDuration {
    final total = videoInfo?.duration;
    if (total == null) return VideoGifRepository.maxSegmentDuration;
    return total < VideoGifRepository.maxSegmentDuration
        ? total
        : VideoGifRepository.maxSegmentDuration;
  }

  /// Effective minimum selectable segment length for the loaded video.
  Duration get minSelectionDuration {
    final total = videoInfo?.duration;
    if (total == null) return VideoGifRepository.minSegmentDuration;
    return total < VideoGifRepository.minSegmentDuration
        ? total
        : VideoGifRepository.minSegmentDuration;
  }

  /// Whether GIF encoding is currently running.
  bool get isExporting => exportStatus == VideoGifExportStatus.exporting;

  /// Whether the user can confirm and generate a GIF now.
  bool get canExport =>
      status == VideoGifEditorStatus.ready &&
      !isExporting &&
      exportStatus != VideoGifExportStatus.success &&
      videoInfo != null &&
      selectedDuration >= minSelectionDuration;

  /// Returns a copy with updated fields.
  VideoGifEditorState copyWith({
    VideoGifEditorStatus? status,
    VideoGifExportStatus? exportStatus,
    VideoClipInfo? videoInfo,
    Map<int, VideoTimelineThumbnail>? thumbnailsBySlot,
    int? thumbnailSlotCount,
    bool? thumbnailsLoading,
    Duration? start,
    Duration? end,
    Duration? playhead,
    bool? isPlaying,
    bool? isScrubbing,
    VideoGifResult? generatedGif,
  }) {
    return VideoGifEditorState(
      status: status ?? this.status,
      exportStatus: exportStatus ?? this.exportStatus,
      videoInfo: videoInfo ?? this.videoInfo,
      thumbnailsBySlot: thumbnailsBySlot ?? this.thumbnailsBySlot,
      thumbnailSlotCount: thumbnailSlotCount ?? this.thumbnailSlotCount,
      thumbnailsLoading: thumbnailsLoading ?? this.thumbnailsLoading,
      start: start ?? this.start,
      end: end ?? this.end,
      playhead: playhead ?? this.playhead,
      isPlaying: isPlaying ?? this.isPlaying,
      isScrubbing: isScrubbing ?? this.isScrubbing,
      generatedGif: generatedGif ?? this.generatedGif,
    );
  }

  @override
  List<Object?> get props => [
    status,
    exportStatus,
    videoInfo,
    thumbnailsBySlot,
    thumbnailSlotCount,
    thumbnailsLoading,
    start,
    end,
    playhead,
    isPlaying,
    isScrubbing,
    generatedGif,
  ];
}
