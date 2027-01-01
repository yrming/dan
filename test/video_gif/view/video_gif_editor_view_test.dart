import 'dart:typed_data';

import 'package:bloc_test/bloc_test.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:dan/status/models/status_composer_photo.dart';
import 'package:dan/video_gif/video_gif.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:video_gif_repository/video_gif_repository.dart';

import '../../helpers/helpers.dart';

class _MockVideoGifEditorCubit extends MockCubit<VideoGifEditorState>
    implements VideoGifEditorCubit;

void main() {
  group(VideoGifEditorView, () {
    late VideoGifEditorCubit cubit;

    const sampleClip = VideoClipInfo(
      path: '/clip.mp4',
      duration: Duration(seconds: 12),
      width: 1280,
      height: 720,
      frameRate: 30,
    );

    setUp(() {
      cubit = _MockVideoGifEditorCubit();
      when(() => cubit.load()).thenAnswer((_) async {});
      when(() => cubit.exportGif()).thenAnswer((_) async {});
      when(
        () => cubit.ensureThumbnailsLoaded(
          totalSlots: any(named: 'totalSlots'),
          firstSlot: any(named: 'firstSlot'),
          lastSlot: any(named: 'lastSlot'),
          maxHeight: any(named: 'maxHeight'),
        ),
      ).thenAnswer((_) async {});
    });

    Future<void> pumpView(
      WidgetTester tester, {
      required VideoGifEditorState state,
      Stream<VideoGifEditorState>? states,
    }) async {
      if (states == null) {
        when(() => cubit.state).thenReturn(state);
      } else {
        whenListen(cubit, states, initialState: state);
      }
      await tester.pumpApp(
        BlocProvider.value(
          value: cubit,
          child: VideoGifEditorView(
            previewBuilder: (_, _) =>
                const SizedBox(key: Key('fake-video-preview')),
          ),
        ),
      );
    }

    testWidgets('renders loading state while inspecting video', (tester) async {
      await pumpView(
        tester,
        state: VideoGifEditorState(status: VideoGifEditorStatus.loading),
      );
      final context = tester.element(find.byType(VideoGifEditorView));

      expect(
        find.text(context.l10n.videoGifEditorLoadingLabel),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const Key('video-gif-editor-confirm')),
            )
            .onPressed,
        isNull,
      );
    });

    testWidgets('renders retry view and reloads on failure', (tester) async {
      await pumpView(
        tester,
        state: VideoGifEditorState(status: VideoGifEditorStatus.failure),
      );
      final context = tester.element(find.byType(VideoGifEditorView));

      expect(find.text(context.l10n.videoGifEditorLoadFailure), findsOneWidget);
      await tester.tap(find.text(context.l10n.retryButtonLabel));
      await tester.pump();

      verify(() => cubit.load()).called(1);
    });

    testWidgets('renders timeline, time range, and triggers export', (
      tester,
    ) async {
      await pumpView(
        tester,
        state: VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: sampleClip,
          start: const Duration(seconds: 1),
          end: const Duration(seconds: 6),
          playhead: const Duration(seconds: 2),
          isPlaying: true,
        ),
      );
      final context = tester.element(find.byType(VideoGifEditorView));

      expect(find.byKey(const Key('fake-video-preview')), findsOneWidget);
      expect(find.byType(VideoTrimTimeline), findsOneWidget);
      expect(find.text('00:01.0 – 00:06.0'), findsOneWidget);
      expect(
        find.text(context.l10n.videoGifEditorSelectedDuration('5.0')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('video-gif-editor-confirm')));
      await tester.pump();

      verify(() => cubit.exportGif()).called(1);
    });

    testWidgets('pops with $StatusComposerPhoto when export succeeds', (
      tester,
    ) async {
      final gifResult = VideoGifResult(
        filePath: '/tmp/out.gif',
        bytes: Uint8List.fromList([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]),
        width: 480,
        height: 270,
        frameCount: 30,
        duration: const Duration(seconds: 2),
      );
      final readyState = VideoGifEditorState(
        status: VideoGifEditorStatus.ready,
        videoInfo: sampleClip,
        end: const Duration(seconds: 2),
      );
      final successState = readyState.copyWith(
        exportStatus: VideoGifExportStatus.success,
        generatedGif: gifResult,
      );
      whenListen(cubit, Stream.value(successState), initialState: readyState);

      StatusComposerPhoto? returned;
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  returned = await context.push<StatusComposerPhoto>('/editor');
                },
                child: const Text('open'),
              ),
            ),
          ),
          GoRoute(
            path: '/editor',
            builder: (_, _) => BlocProvider.value(
              value: cubit,
              child: VideoGifEditorView(
                previewBuilder: (_, _) => const SizedBox.shrink(),
              ),
            ),
          ),
        ],
      );

      await tester.pumpRouterApp(router);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(
        returned,
        equals(
          StatusComposerPhoto(path: '/tmp/out.gif', bytes: gifResult.bytes),
        ),
      );
    });

    testWidgets('shows exporting banner and disables close while exporting', (
      tester,
    ) async {
      await pumpView(
        tester,
        state: VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          exportStatus: VideoGifExportStatus.exporting,
          videoInfo: sampleClip,
          end: const Duration(seconds: 5),
        ),
      );

      final bannerFinder = find.byKey(
        const Key('video-gif-editor-exporting-banner'),
      );
      expect(bannerFinder, findsOneWidget);
      expect(find.text('正在生成动图'), findsOneWidget);
      final cancelFinder = find.byKey(
        const Key('video-gif-editor-cancel-export'),
      );
      expect(cancelFinder, findsOneWidget);
      expect(
        find.descendant(of: cancelFinder, matching: find.text('取消')),
        findsOneWidget,
      );
      final bannerDecoration =
          tester.widget<DecoratedBox>(bannerFinder).decoration as BoxDecoration;
      expect(bannerDecoration.borderRadius, BorderRadius.circular(20));
      final confirmFinder = find.byKey(const Key('video-gif-editor-confirm'));
      expect(tester.widget<FilledButton>(confirmFinder).onPressed, isNull);
      expect(
        find.descendant(
          of: confirmFinder,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: confirmFinder, matching: find.text('完成')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('video-gif-editor-close')))
            .onPressed,
        isNull,
      );

      await tester.tap(cancelFinder);
      await tester.pump();
      verify(() => cubit.cancelExport()).called(1);
    });
  });
}
