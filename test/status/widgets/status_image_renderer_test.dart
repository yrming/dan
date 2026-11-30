import 'dart:ui' as ui;

import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/status/widgets/status_action_button.dart';
import 'package:dan/status/widgets/status_image_renderer.dart';
import 'package:dan/status/widgets/status_photo.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:status_repository/status_repository.dart' as repository;

import '../../helpers/helpers.dart';

void main() {
  group(StatusImageRenderer, () {
    group('render', () {
      testWidgets('includes the loaded avatar and original photo in the PNG', (
        tester,
      ) async {
        await tester.pumpApp(const SizedBox());
        final context = tester.element(find.byType(SizedBox).first);
        final urls = <String>[];
        final renderer = StatusImageRenderer(
          loadImage: (url) async {
            urls.add(url);
            final recorder = ui.PictureRecorder();
            ui.Canvas(recorder).drawColor(
              url == 'avatar'
                  ? const Color(0xFFFF0000)
                  : const Color(0xFF00FF00),
              ui.BlendMode.src,
            );
            final picture = recorder.endRecording();
            try {
              return await picture.toImage(600, 400);
            } finally {
              picture.dispose();
            }
          },
        );
        await tester.runAsync(() async {
          final bytes = await renderer.render(
            context,
            status: _status.copyWith(
              author: const repository.StatusAuthor(
                id: 'author',
                name: '作者',
                screenName: 'author',
                avatarUrl: 'avatar',
              ),
              photo: const repository.StatusPhotoUrls(
                imageUrl: 'original',
                thumbnailUrl: 'thumbnail',
              ),
            ),
          );
          expect(urls, ['avatar', 'original']);
          final codec = await ui.instantiateImageCodec(bytes);
          final frame = await codec.getNextFrame();
          expect(frame.image.width, 1170);
          final pixels = (await frame.image.toByteData())!.buffer.asUint8List();
          var redPixels = 0;
          var greenPixels = 0;
          for (var i = 0; i < pixels.length; i += 4) {
            if (pixels[i] == 255 && pixels[i + 1] == 0) redPixels++;
            if (pixels[i] == 0 && pixels[i + 1] == 255) greenPixels++;
          }
          expect(redPixels, greaterThan(1000));
          expect(greenPixels, greaterThan(10000));
          frame.image.dispose();
          codec.dispose();
        });
        expect(tester.takeException(), isNull);
      });

      testWidgets('exports long text as a full-height 1170-pixel PNG', (
        tester,
      ) async {
        await tester.pumpApp(const SizedBox());
        final context = tester.element(find.byType(SizedBox).first);
        final status = _status.copyWith(
          text: List.filled(100, '正文').join('\n'),
        );
        await tester.runAsync(() async {
          final bytes = await const StatusImageRenderer().render(
            context,
            status: status,
          );
          final codec = await ui.instantiateImageCodec(bytes);
          final frame = await codec.getNextFrame();
          expect(frame.image.width, 1170);
          expect(frame.image.height, greaterThan(6000));
          frame.image.dispose();
          codec.dispose();
        });
        expect(tester.takeException(), isNull);
      });

      testWidgets('fails when an attached photo cannot load', (tester) async {
        await tester.pumpApp(const SizedBox());
        final context = tester.element(find.byType(SizedBox).first);
        final renderer = StatusImageRenderer(
          loadImage: (_) => Future.error(StateError('unavailable')),
        );
        await expectLater(
          renderer.render(
            context,
            status: _status.copyWith(
              photo: const repository.StatusPhotoUrls(imageUrl: 'photo'),
            ),
          ),
          throwsStateError,
        );
      });
    });
  });

  group(StatusImageCard, () {
    testWidgets('keeps the complete timestamp visible at large text sizes', (
      tester,
    ) async {
      await tester.pumpApp(
        const Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: StatusImageRenderer.width,
            child: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(3)),
              child: StatusImageCard(
                status: _status,
                authorName: '作者',
                photoStyle: StatusPhotoStyle.x,
              ),
            ),
          ),
        ),
      );
      final timestamp = find.text(formatFanfouDateTime(_status.createdAt));
      final paragraph = tester.renderObject<RenderParagraph>(timestamp);
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(
        paragraph
            .getBoxesForSelection(
              TextSelection(
                baseOffset: 0,
                extentOffset: paragraph.text.toPlainText().length,
              ),
            )
            .length,
        greaterThan(1),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows the complete time and hides the more button', (
      tester,
    ) async {
      await tester.pumpApp(
        const StatusImageCard(
          status: _status,
          authorName: '作者',
          photoStyle: StatusPhotoStyle.x,
        ),
      );
      expect(
        find.text(formatFanfouDateTime(_status.createdAt)),
        findsOneWidget,
      );
      expect(find.byType(StatusActionButton), findsNothing);
      expect(find.text(_status.text), findsOneWidget);
    });
  });
}

const _status = repository.Status(
  id: 'export',
  text: '完整正文',
  createdAt: '2026-11-30T10:30:00Z',
  author: repository.StatusAuthor(
    id: 'author',
    name: '作者',
    screenName: 'author',
  ),
);
