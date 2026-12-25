import 'dart:async';

import 'package:dan/video_gif/cubit/video_gif_editor_cubit.dart';
import 'package:dan/video_gif/view/video_gif_editor_view.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_gif_repository/video_gif_repository.dart';

/// Route boundary for trimming a selected local video into an animated GIF.
class VideoGifEditorPage extends StatelessWidget {
  const new({required this.videoPath, this.previewBuilder, super.key});

  /// Local path of the picked video.
  final String videoPath;

  /// Optional test hook overriding the native video player widget.
  final VideoGifPreviewBuilder? previewBuilder;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (context) {
        final cubit = VideoGifEditorCubit(
          videoGifRepository: context.read<VideoGifRepository>(),
          videoPath: videoPath,
        );
        unawaited(cubit.load());
        return cubit;
      },
      child: VideoGifEditorView(previewBuilder: previewBuilder),
    );
  }
}
