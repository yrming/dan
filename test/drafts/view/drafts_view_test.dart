import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bloc_test/bloc_test.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/drafts/drafts.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:dan/status/status.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:status_repository/status_repository.dart';

import '../../helpers/helpers.dart';

class _MockDraftsCubit extends MockCubit<DraftsState> implements DraftsCubit;

void main() {
  group(DraftsView, () {
    late DraftsCubit draftsCubit;

    setUp(() {
      draftsCubit = _MockDraftsCubit();
      when(() => draftsCubit.load()).thenAnswer((_) async {});
      when(() => draftsCubit.deleteDraft(any())).thenAnswer((_) async {});
    });

    Future<void> pumpView(
      WidgetTester tester, {
      required DraftsState state,
      Stream<DraftsState>? states,
      ValueChanged<String>? onSelectDraft,
    }) async {
      if (states == null) {
        when(() => draftsCubit.state).thenReturn(state);
      } else {
        whenListen(draftsCubit, states, initialState: state);
      }
      await tester.pumpApp(
        BlocProvider.value(
          value: draftsCubit,
          child: DraftsView(
            authorName: '饭友',
            photoProviderBuilder: (_) => MemoryImage(_transparentPng),
            onSelectDraft: onSelectDraft,
            now: DateTime.utc(2026, 12, 29, 12, 5).toLocal(),
          ),
        ),
      );
    }

    testWidgets('renders a loading indicator while loading drafts', (
      tester,
    ) async {
      await pumpView(tester, state: DraftsState(status: DraftsStatus.loading));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('renders empty message when there are no drafts', (
      tester,
    ) async {
      await pumpView(tester, state: DraftsState(status: DraftsStatus.success));
      final context = tester.element(find.byType(DraftsView));
      expect(find.text(context.l10n.draftsEmptyMessage), findsOneWidget);
    });

    testWidgets('renders retry view on load failure and retries on tap', (
      tester,
    ) async {
      await pumpView(tester, state: DraftsState(status: DraftsStatus.failure));
      final context = tester.element(find.byType(DraftsView));
      expect(find.byType(AppRetryView), findsOneWidget);
      expect(find.text(context.l10n.draftsLoadFailure), findsOneWidget);

      await tester.tap(find.byType(FilledButton));
      await tester.pump();

      verify(() => draftsCubit.load()).called(1);
    });

    testWidgets(
      'renders drafts in status layout with bottom dividers and selects on tap',
      (tester) async {
        String? selectedId;
        await pumpView(
          tester,
          state: DraftsState(
            status: DraftsStatus.success,
            drafts: [
              StatusDraft(
                id: 'draft-text',
                content: '未发出的想法',
                updatedAt: DateTime.utc(2026, 12, 29, 12),
              ),
              StatusDraft(
                id: 'draft-gif',
                content: '',
                updatedAt: DateTime.utc(2026, 12, 29, 11),
                photoPath: '/tmp/clip.gif',
              ),
            ],
          ),
          onSelectDraft: (id) => selectedId = id,
        );
        final context = tester.element(find.byType(DraftsView));

        expect(find.text('未发出的想法'), findsOneWidget);
        expect(find.text('5分钟前'), findsOneWidget);
        expect(find.text(context.l10n.statusComposerGifBadge), findsOneWidget);
        expect(find.byType(StatusActionButton), findsNWidgets(2));
        expect(find.byType(Divider), findsNWidgets(2));

        await tester.tap(find.byKey(const ValueKey('draft-item-draft-text')));
        await tester.pump();

        expect(selectedId, 'draft-text');
      },
    );

    testWidgets(
      'opens delete action sheet from more button and confirms before deleting',
      (tester) async {
        await pumpView(
          tester,
          state: DraftsState(
            status: DraftsStatus.success,
            drafts: [
              StatusDraft(
                id: 'draft-1',
                content: '待删除草稿',
                updatedAt: DateTime.utc(2026, 12, 29, 12),
              ),
            ],
          ),
        );
        final context = tester.element(find.byType(DraftsView));

        await tester.tap(find.byKey(const ValueKey('draft-actions-draft-1')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('draft-action-sheet')), findsOneWidget);
        expect(find.text(context.l10n.draftsDeleteLabel), findsOneWidget);

        await tester.tap(find.byKey(const Key('draft-delete-action')));
        await tester.pumpAndSettle();
        expect(
          find.text(context.l10n.draftsDeleteConfirmTitle),
          findsOneWidget,
        );

        await tester.tap(find.text(context.l10n.draftsDeleteCancelAction));
        await tester.pumpAndSettle();
        verifyNever(() => draftsCubit.deleteDraft(any()));

        await tester.tap(find.byKey(const ValueKey('draft-actions-draft-1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('draft-delete-action')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(context.l10n.draftsDeleteConfirmAction));
        await tester.pumpAndSettle();

        verify(() => draftsCubit.deleteDraft('draft-1')).called(1);
      },
    );

    testWidgets('shows a toast when deleting a draft fails', (tester) async {
      final states = StreamController<DraftsState>();
      addTearDown(states.close);
      final initial = DraftsState(
        status: DraftsStatus.success,
        drafts: [
          StatusDraft(
            id: 'draft-1',
            content: '草稿',
            updatedAt: DateTime.utc(2026, 12, 29, 12),
          ),
        ],
      );
      await pumpView(tester, state: initial, states: states.stream);
      final context = tester.element(find.byType(DraftsView));

      states.add(initial.copyWith(deleteFailureCount: 1));
      await tester.pump();

      expect(find.text(context.l10n.draftsDeleteFailure), findsOneWidget);
    });
  });
}

final Uint8List _transparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aL1sAAAAASUVORK5CYII=',
);
