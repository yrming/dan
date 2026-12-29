import 'package:authentication_repository/authentication_repository.dart';
import 'package:bloc/bloc.dart';
import 'package:dan/authentication/authentication.dart';
import 'package:equatable/equatable.dart';

part 'login_event.dart';
part 'login_state.dart';

/// Coordinates browser-based Fanfou login.
class LoginBloc extends Bloc<LoginEvent, LoginState> {
  /// Creates a login bloc backed by [authenticationRepository].
  factory({
    required AuthenticationRepository authenticationRepository,
    required OAuthAuthorizationService oauthAuthorizationService,
  }) {
    return LoginBloc._(authenticationRepository, oauthAuthorizationService);
  }

  new _(this._authenticationRepository, this._oauthAuthorizationService)
    : super(const LoginState()) {
    on<LoginOAuthRequested>(_onOAuthRequested);
  }

  final AuthenticationRepository _authenticationRepository;
  final OAuthAuthorizationService _oauthAuthorizationService;
  bool _hasActiveOAuthFlow = false;

  @override
  Future<void> close() {
    if (_hasActiveOAuthFlow) {
      _hasActiveOAuthFlow = false;
      _authenticationRepository.cancelOAuthAuthorization();
    }
    return super.close();
  }

  Future<void> _onOAuthRequested(
    LoginOAuthRequested event,
    Emitter<LoginState> emit,
  ) async {
    if (state.isInProgress) return;

    _hasActiveOAuthFlow = true;
    emit(
      state.copyWith(
        status: LoginSubmissionStatus.oauthInProgress,
        errorMessage: null,
      ),
    );
    try {
      final authorizationUri = await _authenticationRepository
          .beginOAuthAuthorization(
            callbackUri: _oauthAuthorizationService.callbackUri,
          );
      if (emit.isDone) return;
      final callbackUri = await _oauthAuthorizationService.authorize(
        authorizationUri,
      );
      if (emit.isDone) return;
      await _authenticationRepository.completeOAuthAuthorization(callbackUri);
      if (emit.isDone) return;
      emit(const LoginState(status: LoginSubmissionStatus.success));
    } on OAuthAuthorizationCancelled {
      if (emit.isDone) return;
      emit(
        state.copyWith(
          status: LoginSubmissionStatus.initial,
          errorMessage: null,
        ),
      );
    } on OAuthAuthorizationLaunchFailure {
      if (emit.isDone) return;
      emit(
        state.copyWith(
          status: LoginSubmissionStatus.oauthFailure,
          errorMessage: null,
        ),
      );
    } on AuthenticationFailure catch (failure) {
      if (emit.isDone) return;
      emit(
        state.copyWith(
          status: _statusForFailure(failure),
          errorMessage: failure is AuthenticationApiFailure
              ? failure.message
              : null,
        ),
      );
    } on Object {
      if (emit.isDone) return;
      emit(
        state.copyWith(
          status: LoginSubmissionStatus.failure,
          errorMessage: null,
        ),
      );
    } finally {
      if (_hasActiveOAuthFlow && !isClosed) {
        _hasActiveOAuthFlow = false;
        _authenticationRepository.cancelOAuthAuthorization();
      }
    }
  }

  LoginSubmissionStatus _statusForFailure(AuthenticationFailure failure) {
    return switch (failure) {
      AuthenticationApiFailure() => LoginSubmissionStatus.apiFailure,
      AuthenticationStorageFailure() => LoginSubmissionStatus.storageFailure,
      OAuthAuthorizationDeniedFailure() => LoginSubmissionStatus.oauthDenied,
      OAuthAuthorizationNotStartedFailure() ||
      InvalidOAuthCallbackFailure() ||
      OAuthAuthorizationStateMismatchFailure() =>
        LoginSubmissionStatus.oauthFailure,
      MalformedAuthenticationResponseFailure() ||
      AuthenticationUnknownFailure() ||
      AccountNotFoundFailure() ||
      AccountUnavailableFailure() => LoginSubmissionStatus.failure,
    };
  }
}
