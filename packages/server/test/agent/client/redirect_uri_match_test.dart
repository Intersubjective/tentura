import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_redirect_uris.dart';

void main() {
  test('a loopback callback can vary only its port', () {
    final redirects = AgentRedirectUris.tryParse([
      'http://127.0.0.1:53111/callback',
      'http://[::1]:8080/callback',
      'http://localhost:3000/callback',
    ]);
    if (redirects == null) fail('Loopback registrations should be accepted');

    expect(redirects.matches('http://127.0.0.1:60000/callback'), isTrue);
    expect(redirects.matches('http://[::1]:60000/callback'), isTrue);
    expect(redirects.matches('http://localhost/callback'), isTrue);
    expect(redirects.matches('http://127.0.0.1:60000/other'), isFalse);
    expect(redirects.matches('http://127.0.0.1:60000/callback?x=1'), isFalse);
    expect(redirects.matches('http://127.0.0.1:60000/callback#x'), isFalse);
    expect(redirects.matches('http://127.0.0.2:60000/callback'), isFalse);
  });

  test('an HTTPS callback must match its registered spelling exactly', () {
    final redirects = AgentRedirectUris.tryParse(['https://app.example/cb']);
    if (redirects == null) fail('HTTPS registrations should be accepted');

    expect(redirects.matches('https://app.example/cb'), isTrue);
    expect(redirects.matches('https://app.example/cb2'), isFalse);
    expect(redirects.matches('https://app.example:443/cb'), isFalse);
    expect(redirects.matches('https://app.example/cb?x=1'), isFalse);
  });
}
