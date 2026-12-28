part of 'authentication_bloc.dart';

/// Application-level authentication state.
sealed class AuthenticationState extends Equatable {
  const new();

  @override
  List<Object?> get props => const [];
}

/// Authentication restoration has not started.
final class AuthenticationInitial extends AuthenticationState {
  /// Creates the initial authentication state.
  const new();
}

/// Stored accounts are being restored or verified.
final class AuthenticationLoadInProgress extends AuthenticationState {
  /// Creates a loading authentication state.
  const new();
}

/// Categorized reason for a failed account switch.
enum AccountSwitchFailureReason {
  /// A network, API, or storage failure prevented switching accounts.
  generic,

  /// The selected account's stored credentials are no longer valid.
  unavailable,
}

/// One account is verified and active.
final class AuthenticationAuthenticated extends AuthenticationState {
  /// Creates an authenticated state from [snapshot].
  const new(
    this.snapshot, {
    this.accountSwitchFailureCount = 0,
    this.accountSwitchFailureMessage,
    this.accountSwitchFailureReason,
    this.signOutFailureCount = 0,
  });

  /// Current accounts and active account.
  final AuthenticationSnapshot snapshot;

  /// Monotonically incremented whenever an account-switch attempt fails.
  final int accountSwitchFailureCount;

  /// Optional server-provided error text from the latest failed switch.
  final String? accountSwitchFailureMessage;

  /// Categorized reason for the latest failed switch, when applicable.
  final AccountSwitchFailureReason? accountSwitchFailureReason;

  /// Monotonically incremented whenever a sign-out attempt fails while an
  /// account remains active.
  final int signOutFailureCount;

  @override
  List<Object?> get props => [
    snapshot,
    accountSwitchFailureCount,
    accountSwitchFailureMessage,
    accountSwitchFailureReason,
    signOutFailureCount,
  ];
}

/// No verified account is currently active.
final class AuthenticationUnauthenticated extends AuthenticationState {
  /// Creates an unauthenticated state from [snapshot].
  const new(this.snapshot);

  /// Accounts retained by the repository, if any.
  final AuthenticationSnapshot snapshot;

  @override
  List<Object?> get props => [snapshot];
}

/// Stored authentication state could not be restored.
final class AuthenticationRestoreFailure extends AuthenticationState {
  /// Creates a sanitized authentication failure state.
  const new();
}
