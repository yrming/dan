import 'dart:ui' as ui;

import 'package:appearance_repository/appearance_repository.dart';
import 'package:dan/app/theme/theme.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/status/widgets/status_action_button.dart';
import 'package:dan/status/widgets/status_image_renderer.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:status_repository/status_repository.dart' as repository;

import '../../helpers/helpers.dart';

void main() {
  group(StatusImageRenderer, () {
    group('render', () {
      for (final style in StatusPhotoStyle.values) {
        for (final tall in [false, true]) {
          testWidgets('exports all edges of a ${tall ? 'tall' : 'wide'} photo '
              'with ${style.name} feed previews', (tester) async {
            await tester.pumpApp(
              const SizedBox(),
              theme: AppTheme.light(
                appearance: AppearanceSettings(statusPhotoStyle: style),
              ),
              themeMode: ThemeMode.light,
            );
            final context = tester.element(find.byType(SizedBox).first);
            final width = tall ? 100 : 1000;
            final height = tall ? 1000 : 100;
            final renderer = StatusImageRenderer(
              loadImage: (_) async {
                final recorder = ui.PictureRecorder();
                final canvas = ui.Canvas(recorder);
                final edge = ui.Paint()..color = const Color(0xFFFF0000);
                canvas
                  ..drawColor(const Color(0xFF00FF00), ui.BlendMode.src)
                  ..drawRect(Rect.fromLTWH(0, 0, width.toDouble(), 10), edge)
                  ..drawRect(
                    Rect.fromLTWH(0, height - 10, width.toDouble(), 10),
                    edge,
                  )
                  ..drawRect(Rect.fromLTWH(0, 0, 10, height.toDouble()), edge)
                  ..drawRect(
                    Rect.fromLTWH(width - 10, 0, 10, height.toDouble()),
                    edge,
                  );
                final picture = recorder.endRecording();
                try {
                  return await picture.toImage(width, height);
                } finally {
                  picture.dispose();
                }
              },
            );
            await tester.runAsync(() async {
              final bytes = await renderer.render(
                context,
                status: _status.copyWith(
                  photo: const repository.StatusPhotoUrls(largeUrl: 'original'),
                ),
              );
              final codec = await ui.instantiateImageCodec(bytes);
              final frame = await codec.getNextFrame();
              try {
                final image = frame.image;
                final pixels = (await image.toByteData())!.buffer.asUint8List();
                var left = image.width;
                var right = -1;
                var top = image.height;
                var bottom = -1;
                bool isRed(int x, int y) {
                  final offset = (y * image.width + x) * 4;
                  return pixels[offset] == 255 &&
                      pixels[offset + 1] == 0 &&
                      pixels[offset + 2] == 0;
                }

                bool isDividerBorder(int x, int y) {
                  final offset = (y * image.width + x) * 4;
                  final r = pixels[offset];
                  final g = pixels[offset + 1];
                  final b = pixels[offset + 2];
                  // 0.5 logical px divider border (#E5E5E5) anti-aliases
                  // slightly against the white background or red photo edge.
                  return (r - 0xE5).abs() <= 20 &&
                      (g - 0xE5).abs() <= 20 &&
                      (b - 0xE5).abs() <= 20;
                }

                for (var y = 0; y < image.height; y++) {
                  for (var x = 0; x < image.width; x++) {
                    if (isRed(x, y)) {
                      if (x < left) left = x;
                      if (x > right) right = x;
                      if (y < top) top = y;
                      if (y > bottom) bottom = y;
                    }
                  }
                }
                expect(right, greaterThan(left));
                expect(bottom, greaterThan(top));

                // Account for the 0.5 logical px (1.5 physical px) divider
                // border painted on all four edges of the photo container.
                final borderPx = (0.5 * StatusImageRenderer.pixelRatio).ceil();
                final outerLeft = left - borderPx;
                final outerRight = right + borderPx;
                final outerTop = top - borderPx;
                final outerBottom = bottom + borderPx;
                expect(
                  (outerRight - outerLeft + 1) / (outerBottom - outerTop + 1),
                  closeTo(width / height, 0.15),
                );
                final centerX = (outerLeft + outerRight) ~/ 2;
                final centerY = (outerTop + outerBottom) ~/ 2;
                expect(isRed(centerX, top + 1), isTrue);
                expect(isRed(centerX, bottom - 1), isTrue);
                expect(isRed(left + 1, centerY), isTrue);
                expect(isRed(right - 1, centerY), isTrue);
                expect(isDividerBorder(centerX, outerTop), isTrue);
                expect(isDividerBorder(centerX, outerBottom), isTrue);
                expect(isDividerBorder(outerLeft, centerY), isTrue);
                expect(isDividerBorder(outerRight, centerY), isTrue);
                final cornerOffset =
                    (style == StatusPhotoStyle.x ? 16 : 8) *
                    StatusImageRenderer.pixelRatio *
                    0.25;
                final cornerX = outerLeft + cornerOffset.round();
                final cornerY = outerTop + cornerOffset.round();
                expect(isRed(cornerX, cornerY), isFalse);
                final cornerPixel = (cornerY * image.width + cornerX) * 4;
                expect(
                  pixels[cornerPixel] == 0 &&
                      pixels[cornerPixel + 1] == 255 &&
                      pixels[cornerPixel + 2] == 0,
                  isFalse,
                  reason: 'photo source should be clipped at the corner',
                );
              } finally {
                frame.image.dispose();
                codec.dispose();
              }
            });
            expect(tester.takeException(), isNull);
          });
        }
      }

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
                largeUrl: 'original',
                imageUrl: 'regular',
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

    for (final style in StatusPhotoStyle.values) {
      testWidgets('draws the divider border around an exported ${style.name} '
          'photo', (tester) async {
        final photo = await tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          ui.Canvas(recorder)
              .drawColor(const Color(0xFFFFFFFF), ui.BlendMode.src);
          final picture = recorder.endRecording();
          try {
            return await picture.toImage(400, 300);
          } finally {
            picture.dispose();
          }
        });
        addTearDown(() => photo?.dispose());

        await tester.pumpApp(
          Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: StatusImageRenderer.width,
              child: StatusImageCard(
                status: _status.copyWith(
                  photo: const repository.StatusPhotoUrls(largeUrl: 'photo'),
                ),
                authorName: '作者',
                photoStyle: style,
                photo: photo,
              ),
            ),
          ),
          theme: AppTheme.light(
            appearance: AppearanceSettings(statusPhotoStyle: style),
          ),
          themeMode: ThemeMode.light,
        );

        final photoContainer = tester.widget<Container>(
          find.ancestor(
            of: find.byType(RawImage),
            matching: find.byType(Container),
          ),
        );
        final foreground =
            photoContainer.foregroundDecoration! as BoxDecoration;
        final expectedRadius = BorderRadius.circular(
          style == StatusPhotoStyle.x ? 16 : 8,
        );
        expect(
          foreground.border,
          Border.all(color: AppColors.danLight.divider, width: 0.5),
        );
        expect(foreground.borderRadius, expectedRadius);
        expect(photoContainer.clipBehavior, Clip.antiAlias);
      });
    }

    testWidgets('loads originUrl when rendering a status card for export', (
      tester,
    ) async {
      await tester.pumpApp(const SizedBox());
      final context = tester.element(find.byType(SizedBox).first);
      final loadedUrls = <String>[];
      final renderer = StatusImageRenderer(
        loadImage: (url) async {
          loadedUrls.add(url);
          final recorder = ui.PictureRecorder();
          ui.Canvas(recorder)
              .drawColor(const Color(0xFF00FF00), ui.BlendMode.src);
          final picture = recorder.endRecording();
          try {
            return await picture.toImage(16, 16);
          } finally {
            picture.dispose();
          }
        },
      );

      await tester.runAsync(() async {
        await renderer.render(
          context,
          status: _status.copyWith(
            photo: const repository.StatusPhotoUrls(
              largeUrl: 'https://example.com/photo.jpg@596w_1l.jpg',
              originUrl: 'https://example.com/photo.jpg',
            ),
          ),
        );
      });

      expect(loadedUrls, ['https://example.com/photo.jpg']);
    });

    testWidgets('falls back to largeUrl when originUrl fails during export', (
      tester,
    ) async {
      await tester.pumpApp(const SizedBox());
      final context = tester.element(find.byType(SizedBox).first);
      final loadedUrls = <String>[];
      final renderer = StatusImageRenderer(
        loadImage: (url) async {
          loadedUrls.add(url);
          if (url == 'https://example.com/photo.jpg') {
            throw StateError('origin 404');
          }
          final recorder = ui.PictureRecorder();
          ui.Canvas(recorder)
              .drawColor(const Color(0xFF00FF00), ui.BlendMode.src);
          final picture = recorder.endRecording();
          try {
            return await picture.toImage(16, 16);
          } finally {
            picture.dispose();
          }
        },
      );

      await tester.runAsync(() async {
        final bytes = await renderer.render(
          context,
          status: _status.copyWith(
            photo: const repository.StatusPhotoUrls(
              largeUrl: 'https://example.com/photo.jpg@596w_1l.jpg',
              originUrl: 'https://example.com/photo.jpg',
            ),
          ),
        );
        expect(bytes, isNotEmpty);
      });

      expect(loadedUrls, [
        'https://example.com/photo.jpg',
        'https://example.com/photo.jpg@596w_1l.jpg',
      ]);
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
