import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:appearance_repository/appearance_repository.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:dan/app/theme/theme.dart';
import 'package:dan/status/cubit/status_detail_cubit.dart';
import 'package:dan/status/services/status_image_actions_service.dart';
import 'package:dan/status/view/status_detail_page.dart';
import 'package:dan/status/widgets/status_action_button.dart';
import 'package:dan/status/widgets/status_list_item.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:status_repository/status_repository.dart' as repository;

import '../../helpers/helpers.dart';

class _MockImageActions extends Mock implements StatusImageActionsService;

class _MockDetailCubit extends MockCubit<StatusDetailState>
    implements StatusDetailCubit;

void main() {
  group('status image export entry points', () {
    late StatusImageActionsService actions;
    late StatusDetailCubit cubit;
    late Completer<Uint8List> exported;

    setUpAll(() {
      registerFallbackValue(Uint8List(0));
      registerFallbackValue(Rect.zero);
    });

    setUp(() {
      actions = _MockImageActions();
      cubit = _MockDetailCubit();
      when(() => actions.savePngToGallery(any())).thenAnswer((
        invocation,
      ) async {
        exported.complete(invocation.positionalArguments.single as Uint8List);
      });
      when(
        () => actions.sharePng(
          any(),
          sharePositionOrigin: any(named: 'sharePositionOrigin'),
        ),
      ).thenAnswer((invocation) async {
        exported.complete(invocation.positionalArguments.single as Uint8List);
      });
    });

    for (final style in StatusPhotoStyle.values) {
      for (final action in ['save', 'share']) {
        testWidgets('$action exports the same PNG '
            'from the list and detail with $style', (tester) async {
          const status = repository.Status(
            id: 'export',
            text: 'Complete status photo',
            createdAt: 'Tue Jul 28 00:00:00 +0000 2026',
            source: '<a href="https://example.com">Example client</a>',
            author: repository.StatusAuthor(
              id: 'author',
              name: 'Author',
              screenName: 'author',
            ),
          );
          when(() => cubit.state).thenReturn(
            StatusDetailState(
              status: StatusDetailStatus.success,
              statusDetail: status,
              contextStatus: StatusDetailStatus.success,
            ),
          );

          Future<Uint8List> export({required bool detail}) async {
            await tester.runAsync(() async {
              exported = Completer<Uint8List>();
            });
            await tester.pumpApp(
              RepositoryProvider<StatusImageActionsService>.value(
                value: actions,
                child: MediaQuery(
                  data: const MediaQueryData(size: Size(800, 600)),
                  child: Scaffold(
                    body: detail
                        ? BlocProvider.value(
                            value: cubit,
                            child: const StatusDetailView(
                              userId: 'author',
                              statusId: 'export',
                            ),
                          )
                        : const SingleChildScrollView(
                            child: StatusListItem(
                              status: status,
                              photoHeroScope: 'home',
                            ),
                          ),
                  ),
                ),
              ),
              theme: AppTheme.light(
                appearance: AppearanceSettings(statusPhotoStyle: style),
              ),
              themeMode: ThemeMode.light,
            );
            await tester.pumpTransition();
            await tester.ensureVisible(find.byType(StatusActionButton));
            await tester.pump();
            await tester.tap(
              find.byKey(const Key('wechat-status-action-hit-target')),
            );
            await tester.pumpTransition();
            await tester.tap(find.byKey(Key('status-$action-action')));
            await tester.pumpTransition();
            expect(find.byType(CircularProgressIndicator), findsOneWidget);
            final bytes = await tester.runAsync(
              () => exported.future.timeout(const Duration(seconds: 10)),
            );
            await tester.pumpTransition();
            await tester.pumpToastDismissal();
            return bytes!;
          }

          final listPng = await export(detail: false);
          final detailPng = await export(detail: true);
          expect(detailPng, orderedEquals(listPng));
          await tester.runAsync(() async {
            final codec = await ui.instantiateImageCodec(detailPng);
            final frame = await codec.getNextFrame();
            expect(frame.image.width, 1170);
            frame.image.dispose();
            codec.dispose();
          });
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
