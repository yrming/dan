import 'package:authentication_repository/src/models/models.dart';
import 'package:fanfou/fanfou.dart' as fanfou;
import 'package:http/http.dart' as http;

/// Creates isolated clients using Fanfou's official HTTPS endpoints.
///
/// Consumer credentials are supplied by the application composition root and
/// are never retained in account sessions. Every invocation returns a fresh
/// [fanfou.FanfouClient] so OAuth credentials cannot cross account boundaries,
/// while sharing a single underlying [http.Client] for HTTP keep-alive and TLS
/// session reuse.
///
/// This factory does not accept configurable endpoints, preventing credentials
/// from being redirected to an arbitrary host.
final class FanfouAuthenticationClientFactory {
  /// Creates a Fanfou authentication client factory.
  factory FanfouAuthenticationClientFactory({
    required String consumerKey,
    required String consumerSecret,
    Duration requestTimeout = defaultRequestTimeout,
    Duration uploadTimeout = defaultUploadTimeout,
    http.Client? httpClient,
  }) {
    if (consumerKey.isEmpty || consumerSecret.isEmpty) {
      throw ArgumentError('Fanfou consumer credentials must not be empty.');
    }
    if (requestTimeout <= Duration.zero) {
      throw ArgumentError.value(
        requestTimeout,
        'requestTimeout',
        'Must be positive.',
      );
    }
    if (uploadTimeout <= Duration.zero) {
      throw ArgumentError.value(
        uploadTimeout,
        'uploadTimeout',
        'Must be positive.',
      );
    }
    return FanfouAuthenticationClientFactory._(
      consumerKey,
      consumerSecret,
      requestTimeout,
      uploadTimeout,
      httpClient ?? http.Client(),
      httpClient == null,
    );
  }

  FanfouAuthenticationClientFactory._(
    this._consumerKey,
    this._consumerSecret,
    this._requestTimeout,
    this._uploadTimeout,
    this._httpClient,
    this._ownsHttpClient,
  );

  /// Default timeout applied to standard Fanfou API and OAuth requests.
  static const defaultRequestTimeout = Duration(seconds: 20);

  /// Default timeout applied to photo upload requests.
  static const defaultUploadTimeout = Duration(seconds: 90);

  static const _apiBaseUrl = 'https://api.fanfou.com';
  static const _oauthBaseUrl = 'https://fanfou.com';

  final String _consumerKey;
  final String _consumerSecret;
  final Duration _requestTimeout;
  final Duration _uploadTimeout;
  final http.Client _httpClient;
  final bool _ownsHttpClient;

  /// Creates an unauthenticated client or one scoped to [session].
  fanfou.FanfouClient call({AuthenticationSession? session}) {
    return fanfou.FanfouClient(
      consumerKey: _consumerKey,
      consumerSecret: _consumerSecret,
      oauthToken: session?.token,
      oauthTokenSecret: session?.tokenSecret,
      requestTimeout: _requestTimeout,
      uploadTimeout: _uploadTimeout,
      httpClient: _httpClient,
      // Keep the official hosts explicit so an SDK default change cannot
      // redirect authentication traffic.
      // ignore: avoid_redundant_argument_values
      baseUrl: _apiBaseUrl,
      // Keep OAuth requests on the official host independently of SDK defaults.
      // ignore: avoid_redundant_argument_values
      oauthBaseUrl: _oauthBaseUrl,
    );
  }

  /// Closes the shared HTTP client if owned by this factory.
  void close() {
    if (_ownsHttpClient) {
      _httpClient.close();
    }
  }
}
