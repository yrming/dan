import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:bloc_test/bloc_test.dart';
import 'package:dan/status/cubit/status_image_export_cubit.dart';
import 'package:dan/status/services/status_image_actions_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockImageActions extends Mock implements StatusImageActionsService;

void main() {
  group(StatusImageExportCubit, () {
    late StatusImageActionsService actions;
    late Uint8List bytes;

    setUpAll(() {
      registerFallbackValue(Uint8List(0));
      registerFallbackValue(Rect.zero);
    });

    setUp(() {
      actions = _MockImageActions();
      bytes = Uint8List.fromList([137, 80, 78, 71]);
      when(() => actions.savePngToGallery(any())).thenAnswer((_) async {});
      when(
        () => actions.sharePng(
          any(),
          sharePositionOrigin: any(named: 'sharePositionOrigin'),
        ),
      ).thenAnswer((_) async {});
    });

    StatusImageExportCubit build() =>
        StatusImageExportCubit(imageActions: actions);

    group('exportRequested', () {
      blocTest<StatusImageExportCubit, StatusImageExportState>(
        'starts idle',
        build: build,
        verify: (cubit) => expect(cubit.state, StatusImageExportState.initial),
      );

      for (final share in [false, true]) {
        blocTest<StatusImageExportCubit, StatusImageExportState>(
          'renders then passes the PNG to the platform for share=$share',
          build: build,
          act: (cubit) => cubit.exportRequested(
            render: () async => bytes,
            share: share,
            sharePositionOrigin: const Rect.fromLTWH(10, 20, 1, 1),
          ),
          expect: () => [
            StatusImageExportState.inProgress,
            StatusImageExportState.success,
          ],
          verify: (_) {
            if (share) {
              verify(
                () => actions.sharePng(
                  bytes,
                  sharePositionOrigin: const Rect.fromLTWH(10, 20, 1, 1),
                ),
              ).called(1);
              verifyNever(() => actions.savePngToGallery(any()));
            } else {
              verify(() => actions.savePngToGallery(bytes)).called(1);
            }
          },
        );

        blocTest<StatusImageExportCubit, StatusImageExportState>(
          'emits failure when the platform action fails for share=$share',
          setUp: () {
            when(() => actions.savePngToGallery(any()))
                .thenThrow(const StatusImageGallerySaveFailure());
            when(() => actions.sharePng(any()))
                .thenThrow(const StatusImageShareFailure());
          },
          build: build,
          act: (cubit) =>
              cubit.exportRequested(render: () async => bytes, share: share),
          expect: () => [
            StatusImageExportState.inProgress,
            StatusImageExportState.failure,
          ],
        );
      }

      for (final empty in [false, true]) {
        blocTest<StatusImageExportCubit, StatusImageExportState>(
          'does not invoke platform actions when rendering '
          '${empty ? 'returns no image' : 'fails'}',
          build: build,
          act: (cubit) => cubit.exportRequested(
            render: () async {
              if (empty) return Uint8List(0);
              throw StateError('Image unavailable');
            },
            share: false,
          ),
          expect: () => [
            StatusImageExportState.inProgress,
            StatusImageExportState.failure,
          ],
          verify: (_) => verifyZeroInteractions(actions),
        );
      }

      blocTest<StatusImageExportCubit, StatusImageExportState>(
        'ignores another action while rendering',
        build: build,
        act: (cubit) async {
          final pending = Completer<Uint8List>();
          final first = cubit.exportRequested(
            render: () => pending.future,
            share: false,
          );
          await cubit.exportRequested(
            render: () => throw StateError('Must not render twice'),
            share: true,
          );
          pending.complete(bytes);
          await first;
        },
        expect: () => [
          StatusImageExportState.inProgress,
          StatusImageExportState.success,
        ],
        verify: (_) => verify(() => actions.savePngToGallery(bytes)).called(1),
      );
    });
  });
}
