import 'dart:ui' show ErrorCallback;

import 'package:bloc/bloc.dart';
import 'package:dan/bootstrap.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestCubit extends Cubit<int> {
  new() : super(0);

  void fail(Object error, StackTrace stackTrace) => addError(error, stackTrace);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('bootstrap', () {
    late FlutterExceptionHandler? originalFlutterErrorHandler;
    late ErrorCallback? originalPlatformErrorHandler;
    late BlocObserver originalBlocObserver;

    setUp(() {
      originalFlutterErrorHandler = FlutterError.onError;
      originalPlatformErrorHandler = PlatformDispatcher.instance.onError;
      originalBlocObserver = Bloc.observer;
    });

    tearDown(() {
      FlutterError.onError = originalFlutterErrorHandler;
      PlatformDispatcher.instance.onError = originalPlatformErrorHandler;
      Bloc.observer = originalBlocObserver;
    });

    test('runs the built widget and forwards Flutter and platform errors '
        'to the configured reporter', () async {
      final reported =
          <({Object error, StackTrace? stackTrace, String? context})>[];
      Widget? launchedApp;
      const app = SizedBox.shrink();

      await bootstrap(
        () => app,
        onError: (error, stackTrace, {context}) {
          reported.add((
            error: error,
            stackTrace: stackTrace,
            context: context,
          ));
        },
        runAppCallback: (widget) => launchedApp = widget,
      );

      expect(launchedApp, same(app));

      final flutterError = StateError('layout failed');
      final flutterStack = StackTrace.current;
      FlutterError.onError!(
        FlutterErrorDetails(
          exception: flutterError,
          stack: flutterStack,
          context: ErrorDescription('during build'),
        ),
      );

      final platformError = StateError('unhandled async');
      final platformStack = StackTrace.current;
      final handled = PlatformDispatcher.instance.onError!(
        platformError,
        platformStack,
      );

      expect(handled, isTrue);
      expect(reported, hasLength(2));
      expect(reported[0].error, same(flutterError));
      expect(reported[0].stackTrace, same(flutterStack));
      expect(reported[0].context, 'during build');
      expect(reported[1].error, same(platformError));
      expect(reported[1].stackTrace, same(platformStack));
      expect(reported[1].context, 'PlatformDispatcher.onError');
    });

    test('leaves uncaught platform errors unhandled when no custom reporter '
        'is configured', () async {
      await bootstrap(() => const SizedBox.shrink(), runAppCallback: (_) {});

      final handled = PlatformDispatcher.instance.onError!(
        StateError('fatal'),
        StackTrace.current,
      );

      expect(handled, isFalse);
    });
  });

  group(AppBlocObserver, () {
    test('forwards Bloc errors to onReportError', () {
      final reported =
          <({Object error, StackTrace? stackTrace, String? context})>[];
      final observer = AppBlocObserver(
        onReportError: (error, stackTrace, {context}) {
          reported.add((
            error: error,
            stackTrace: stackTrace,
            context: context,
          ));
        },
      );
      final cubit = _TestCubit();
      addTearDown(cubit.close);

      final error = StateError('cubit boom');
      final stack = StackTrace.current;
      observer.onError(cubit, error, stack);

      expect(reported, hasLength(1));
      expect(reported.single.error, same(error));
      expect(reported.single.stackTrace, same(stack));
      expect(reported.single.context, '_TestCubit');
    });
  });
}
