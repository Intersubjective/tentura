import 'package:test/test.dart';

import 'package:tentura_server/api/http/request_log_sanitizer.dart';

const _avatarRedirect =
    '%2Fapi%2Fv2%2Fprivate-avatars%3FobjectKey%3D'
    'private%252Fowner123%252Fphoto.jpg';
const _redirect = 'GET /api/v2/auth/google?returnTo=$_avatarRedirect&y=2';

void main() {
  test('redacts every magic-link token in the verify query', () {
    final log = sanitizeRequestLogMessage(
      'GET /auth/email/verify?t=first&%EF%BB%BFt=second&t=third&x=1',
    );

    expect(
      log,
      [
        'GET /auth/email/verify?t=<redacted>',
        '%EF%BB%BFt=<redacted>',
        't=<redacted>',
        'x=1',
      ].join('&'),
    );
  });

  for (final query in [
    'code=4%2F0secret-code&state=opaque&x=1',
    'state=opaque&code=4%2F0secret-code&x=1',
  ]) {
    test('redacts the authorization code of a callback with ?$query', () {
      final log = sanitizeRequestLogMessage(
        'GET /api/auth/telegram/callback?$query',
      );

      expect(log, startsWith('GET /api/auth/telegram/callback?'));
      expect(log, contains(RegExp(r'[?&]code=<redacted>(&|$)')));
      expect(log, isNot(contains('secret-code')));
      expect(log, contains('x=1'));
    });
  }

  test('redacts an encoded magic link inside a redirect query', () {
    final login = Uri(
      path: '/api/v2/auth/google',
      queryParameters: {
        'returnTo': '/auth/email/verify?t=token',
        'x': '1',
      },
    );

    final log = sanitizeRequestLogMessage('GET $login');

    expect(log, 'GET /api/v2/auth/google?returnTo=<redacted>&x=1');
  });

  test(
    'redacts a redirect avatar key alongside direct sensitive parameters',
    () {
      final query = [
        'objectKey=private%2Fowner%2Fdirect.jpg',
        '_qa_token=secret',
        '%EF%BB%BF_qa_token=bom-secret',
        '%EF%BB%BFobjectKey=private%2Fowner%2Fbom.jpg',
        'x=1',
      ].join('&');
      final direct = sanitizeRequestLogMessage(
        'GET /api/v2/private-avatars?$query',
      );

      expect(direct, contains('objectKey=<redacted>&_qa_token=<redacted>'));
      expect(direct, contains('%EF%BB%BF_qa_token=<redacted>'));
      expect(direct, contains('%EF%BB%BFobjectKey=<redacted>'));
      expect(direct, isNot(contains(RegExp('secret|direct[.]jpg|bom[.]jpg'))));
      expect(direct, contains('x=1'));

      final log = sanitizeRequestLogMessage(_redirect);
      expect(log, contains('y=2'));
      expect(log, isNot(contains(RegExp('owner123|photo[.]jpg'))));
    },
  );

  test('redacts an avatar key inside two successive redirects', () {
    final avatar = Uri(
      path: '/api/v2/private-avatars',
      queryParameters: {'objectKey': 'private/owner456/another.jpg'},
    );
    final callback = Uri(
      path: '/callback',
      queryParameters: {'continue': avatar.toString()},
    );
    final login = Uri(
      path: '/api/v2/auth/google',
      queryParameters: {'returnTo': callback.toString(), 'y': '2'},
    );

    final log = sanitizeRequestLogMessage('GET $login');

    expect(log, startsWith('GET /api/v2/auth/google?'));
    expect(log, contains('y=2'));
    expect(log, isNot(contains(RegExp('owner456|another[.]jpg'))));
  });
}
