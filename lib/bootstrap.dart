import 'dart:async';
import 'dart:developer';

import 'package:bloc/bloc.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Callback that reports uncaught Flutter, platform, or Bloc errors.
typedef AppErrorReporter = void Function(
  Object error,
  StackTrace? stackTrace, {
  String? context,
});

/// Observes Bloc state transitions in debug mode and forwards Bloc errors to
/// an optional [AppErrorReporter].
class AppBlocObserver extends BlocObserver {
  /// Creates an application Bloc observer.
  const new({this.onReportError});

  /// Optional production error reporter invoked on unhandled Bloc errors.
  final AppErrorReporter? onReportError;

  @override
  void onChange(BlocBase<dynamic> bloc, Change<dynamic> change) {
    super.onChange(bloc, change);
    if (kDebugMode) {
      log('onChange(${bloc.runtimeType}, $change)', name: 'bloc');
    }
  }

  @override
  void onError(BlocBase<dynamic> bloc, Object error, StackTrace stackTrace) {
    if (kDebugMode) {
      log(
        'onError(${bloc.runtimeType}, $error)',
        error: error,
        stackTrace: stackTrace,
        name: 'bloc',
      );
    }
    onReportError?.call(error, stackTrace, context: '${bloc.runtimeType}');
    super.onError(bloc, error, stackTrace);
  }
}

/// Initializes global error handling, Bloc observation, and starts the app.
Future<void> bootstrap(
  FutureOr<Widget> Function() builder, {
  AppErrorReporter? onError,
  void Function(Widget app)? runAppCallback,
}) async {
  FlutterError.onError = (details) {
    if (kDebugMode) {
      FlutterError.presentError(details);
    }
    if (onError != null) {
      onError(
        details.exception,
        details.stack,
        context: details.context?.toDescription(),
      );
    } else if (!kDebugMode) {
      FlutterError.presentError(details);
    }
  };

  PlatformDispatcher.instance.onError = (error, stackTrace) {
    if (kDebugMode) {
      log(
        'Unhandled platform error',
        error: error,
        stackTrace: stackTrace,
        name: 'bootstrap',
      );
    }
    if (onError != null) {
      onError(error, stackTrace, context: 'PlatformDispatcher.onError');
      return true;
    }
    return false;
  };

  if (kDebugMode || onError != null) {
    Bloc.observer = AppBlocObserver(onReportError: onError);
  }

  (runAppCallback ?? runApp)(await builder());
}
