import 'package:authentication_repository/authentication_repository.dart';
import 'package:http/http.dart' as http;
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class _MockHttpClient extends Mock implements http.Client {}

void main() {
  group(FanfouAuthenticationClientFactory, () {
    group('constructor', () {
      test('rejects empty consumer credentials', () {
        expect(
          () => FanfouAuthenticationClientFactory(
            consumerKey: '',
            consumerSecret: 'secret',
          ),
          throwsArgumentError,
        );
        expect(
          () => FanfouAuthenticationClientFactory(
            consumerKey: 'key',
            consumerSecret: '',
          ),
          throwsArgumentError,
        );
      });

      test('rejects non-positive timeouts', () {
        expect(
          () => FanfouAuthenticationClientFactory(
            consumerKey: 'key',
            consumerSecret: 'secret',
            requestTimeout: Duration.zero,
          ),
          throwsArgumentError,
        );
        expect(
          () => FanfouAuthenticationClientFactory(
            consumerKey: 'key',
            consumerSecret: 'secret',
            uploadTimeout: const Duration(seconds: -1),
          ),
          throwsArgumentError,
        );
      });
    });

    group('call', () {
      test('creates a fresh client for every invocation', () {
        final subject = FanfouAuthenticationClientFactory(
          consumerKey: 'key',
          consumerSecret: 'secret',
        );
        addTearDown(subject.close);

        final firstClient = subject();
        final secondClient = subject();

        expect(firstClient, isNot(same(secondClient)));
        expect(firstClient.oauth.baseUrl, 'https://api.fanfou.com');
        expect(firstClient.oauth.oauthBaseUrl, 'https://fanfou.com');
        expect(
          firstClient.oauth.requestTimeout,
          FanfouAuthenticationClientFactory.defaultRequestTimeout,
        );
        expect(
          firstClient.oauth.uploadTimeout,
          FanfouAuthenticationClientFactory.defaultUploadTimeout,
        );
        expect(firstClient.oauth.oauthToken, isNull);
        expect(firstClient.oauth.oauthTokenSecret, isNull);
        firstClient.close();
        secondClient.close();
      });

      test('configures only the supplied account session', () {
        final subject = FanfouAuthenticationClientFactory(
          consumerKey: 'key',
          consumerSecret: 'secret',
        );
        addTearDown(subject.close);
        const session = AuthenticationSession(
          accountId: 'account-id',
          token: 'token',
          tokenSecret: 'token-secret',
        );

        final authenticatedClient = subject(session: session);
        final unauthenticatedClient = subject();

        expect(authenticatedClient.oauth.oauthToken, session.token);
        expect(authenticatedClient.oauth.oauthTokenSecret, session.tokenSecret);
        expect(unauthenticatedClient.oauth.oauthToken, isNull);
        expect(unauthenticatedClient.oauth.oauthTokenSecret, isNull);
        authenticatedClient.close();
        unauthenticatedClient.close();
      });

      test('reuses an injected http client without closing it per request', () {
        final httpClient = _MockHttpClient();
        final subject = FanfouAuthenticationClientFactory(
          consumerKey: 'key',
          consumerSecret: 'secret',
          requestTimeout: const Duration(seconds: 12),
          uploadTimeout: const Duration(seconds: 45),
          httpClient: httpClient,
        );

        final client = subject();
        expect(client.oauth.requestTimeout, const Duration(seconds: 12));
        expect(client.oauth.uploadTimeout, const Duration(seconds: 45));
        client.close();
        subject.close();

        verifyNever(httpClient.close);
      });
    });
  });
}
