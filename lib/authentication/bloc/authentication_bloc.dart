import 'package:authentication_repository/authentication_repository.dart';
import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';

part 'authentication_event.dart';
part 'authentication_state.dart';

/// Keeps the application synchronized with the authentication repository.
class AuthenticationBloc
    extends Bloc<AuthenticationEvent, AuthenticationState> {
  /// Creates an application-level authentication bloc.
  factory({required AuthenticationRepository authenticationRepository}) {
    return AuthenticationBloc._(authenticationRepository);
  }

  new _(this._authenticationRepository) : super(const AuthenticationInitial()) {
    on<AuthenticationSubscriptionRequested>(
      _onSubscriptionRequested,
      transformer: restartable(),
    );
    on<AuthenticationSignOutRequested>(
      _onSignOutRequested,
      transformer: sequential(),
    );
    on<AuthenticationAccountSwitchRequested>(
      _onAccountSwitchRequested,
      transformer: sequential(),
    );
  }

  final AuthenticationRepository _authenticationRepository;
  int _accountSwitchFailureCount = 0;
  int _signOutFailureCount = 0;

  Future<void> _onSignOutRequested(
    AuthenticationSignOutRequested event,
    Emitter<AuthenticationState> emit,
  ) async {
    final accountId =
        _authenticationRepository.currentAuthentication.activeAccount?.id;
    if (accountId == null) {
      return;
    }
    try {
      await _authenticationRepository.removeAccount(accountId);
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      if (emit.isDone) return;
      final current = _authenticationRepository.currentAuthentication;
      if (current.activeAccount == null && current.accounts.isNotEmpty) {
        emit(const AuthenticationRestoreFailure());
        return;
      }
      final currentState = state;
      if (currentState is! AuthenticationAuthenticated) return;
      _signOutFailureCount += 1;
      emit(
        AuthenticationAuthenticated(
          currentState.snapshot,
          accountSwitchFailureCount: currentState.accountSwitchFailureCount,
          accountSwitchFailureMessage: currentState.accountSwitchFailureMessage,
          accountSwitchFailureReason: currentState.accountSwitchFailureReason,
          signOutFailureCount: _signOutFailureCount,
        ),
      );
    }
  }

  Future<void> _onAccountSwitchRequested(
    AuthenticationAccountSwitchRequested event,
    Emitter<AuthenticationState> emit,
  ) async {
    try {
      await _authenticationRepository.switchAccount(event.accountId);
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      if (emit.isDone) return;
      final current = state;
      if (current is! AuthenticationAuthenticated) return;
      _accountSwitchFailureCount += 1;
      final reason = error is AccountUnavailableFailure
          ? AccountSwitchFailureReason.unavailable
          : AccountSwitchFailureReason.generic;
      final message = error is AuthenticationApiFailure ? error.message : null;
      emit(
        AuthenticationAuthenticated(
          current.snapshot,
          accountSwitchFailureCount: _accountSwitchFailureCount,
          accountSwitchFailureMessage: message,
          accountSwitchFailureReason: reason,
          signOutFailureCount: current.signOutFailureCount,
        ),
      );
    }
  }

  Future<void> _onSubscriptionRequested(
    AuthenticationSubscriptionRequested event,
    Emitter<AuthenticationState> emit,
  ) async {
    if (state is! AuthenticationInitial &&
        state is! AuthenticationRestoreFailure) {
      return;
    }

    emit(const AuthenticationLoadInProgress());
    await emit.forEach(
      _authenticationSnapshots(),
      onData: _stateFromSnapshot,
      onError: (error, stackTrace) => const AuthenticationRestoreFailure(),
    );
  }

  Stream<AuthenticationSnapshot> _authenticationSnapshots() async* {
    yield await _authenticationRepository.restoreAccounts();
    yield* _authenticationRepository.authentication;
  }

  AuthenticationState _stateFromSnapshot(AuthenticationSnapshot snapshot) {
    return switch (snapshot.status) {
      AuthenticationStatus.unknown => const AuthenticationLoadInProgress(),
      AuthenticationStatus.authenticated => AuthenticationAuthenticated(
        snapshot,
      ),
      AuthenticationStatus.unauthenticated => AuthenticationUnauthenticated(
        snapshot,
      ),
    };
  }
}
