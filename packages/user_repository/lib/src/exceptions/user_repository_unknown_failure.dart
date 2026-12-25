/// Thrown when a user repository request fails for an unexpected reason.
final class UserRepositoryUnknownFailure implements Exception {
  /// Creates a sanitized unknown failure.
  const UserRepositoryUnknownFailure({this.cause});

  /// Original error for logging and debugging, when available.
  final Object? cause;
}
