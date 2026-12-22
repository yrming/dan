import 'package:dan/app/theme/theme.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/helpers.dart';

void main() {
  group(AppEmptyView, () {
    group('illustration', () {
      const semanticLabel = '暂无内容';

      testWidgets('shows the illustration without a message', (tester) async {
        await tester.pumpApp(
          const Scaffold(body: AppEmptyView(semanticLabel: semanticLabel)),
        );

        expect(find.byType(SvgPicture), findsOneWidget);
        expect(find.byType(Text), findsNothing);
      });

      testWidgets('announces the semantic label to screen readers', (
        tester,
      ) async {
        final semanticsHandle = tester.ensureSemantics();
        await tester.pumpApp(
          const Scaffold(body: AppEmptyView(semanticLabel: semanticLabel)),
        );

        final semantics = tester.getSemantics(
          find.bySemanticsLabel(semanticLabel),
        );

        expect(semantics.label, semanticLabel);
        expect(semantics.flagsCollection.isImage, isTrue);
        semanticsHandle.dispose();
      });
    });

    group('message', () {
      const message = '如果白痴都会飞\n我简直活在机场周围';

      testWidgets('shows the message in place of the illustration', (
        tester,
      ) async {
        await tester.pumpApp(
          const Scaffold(body: AppEmptyView(message: message)),
        );
        final context = tester.element(find.byType(AppEmptyView));

        final text = find.text(message);
        expect(text, findsOneWidget);
        expect(find.byType(SvgPicture), findsNothing);
        final textRect = tester.getRect(text);
        final viewRect = tester.getRect(find.byType(AppEmptyView));
        expect(textRect.center.dx, closeTo(viewRect.center.dx, 0.01));
        expect(textRect.center.dy, closeTo(viewRect.center.dy, 0.01));
        expect(tester.widget<Text>(text).textAlign, TextAlign.center);
        expect(
          tester.widget<Text>(text).style?.color,
          context.appColors.textSecondary,
        );
      });

      testWidgets('announces the message to screen readers', (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        await tester.pumpApp(
          const Scaffold(body: AppEmptyView(message: message)),
        );

        final semantics = tester.getSemantics(find.bySemanticsLabel(message));

        expect(semantics.label, message);
        semanticsHandle.dispose();
      });
    });
  });
}
