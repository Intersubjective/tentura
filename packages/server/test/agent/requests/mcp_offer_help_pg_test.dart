@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import 'mcp_request_pg_fixture.dart';
import 'mcp_respond_pg_fixture.dart';

Future<void> main() => RequestPgFixture.register('offer_help', (fixture) {
  group('Offering help on a Request', () {
    test(
      'a clean message makes an active offer without confirmation',
      () async {
        final data = fixture();
        final id = await data.seedResponseRequest();
        const message = 'I can bring moving blankets.';
        expect(await data.offers(id), isEmpty);

        expectApplied(
          await data.call(offerHelpTool, 'offer-blankets', {
            'request_id': id,
            'message': message,
          }),
        );

        expect(
          (await data.offers(id)).single,
          allOf(
            containsPair('user_id', data.owner),
            containsPair('status', activeOffer),
            containsPair('message', message),
          ),
        );
      },
    );

    test('a stored contact email is not shared until confirmed', () async {
      final data = fixture();
      const email = 'courier@example.com';
      await importPhantomContact(data.privacy, data.owner, email: email);
      final id = await data.seedResponseRequest();
      const message = 'Write to $email to arrange pickup.';
      final args = {'request_id': id, 'message': message};

      final pending = expectPrivacyRefusal(
        await data.call(offerHelpTool, 'offer-pickup', args),
        storedContactReason,
        [email],
      );
      expect(await data.offers(id), isEmpty);

      expectApplied(
        await data.call(offerHelpTool, pending, args, confirm: true),
      );
      expect(
        (await data.offers(id)).single,
        allOf(
          containsPair('user_id', data.owner),
          containsPair('status', activeOffer),
          containsPair('message', message),
        ),
      );
    });

    test('an unreadable published Request is reported as not found', () async {
      final data = fixture();
      final id = await data.seedResponseRequest(forwarded: false);
      final response = await data.call(offerHelpTool, 'offer-on-private', {
        'request_id': id,
        'message': 'I can help with the move.',
      });
      final result = requireResult(response);
      expect(result['isError'], isTrue, reason: response.body);
      expect(
        toolErrorDetails(result),
        containsPair('code', isIn(['not_found', 'request_not_found'])),
        reason: response.body,
      );
      expect(await data.offers(id), isEmpty);
    });

    test('a read-only grant cannot offer on a readable Request', () async {
      final data = fixture();
      final id = await data.seedResponseRequest();
      await data.expectWriteScopeRequired(offerHelpTool, {
        'request_id': id,
        'message': 'I can help with the move.',
      });
      expect(await data.offers(id), isEmpty);
    });
  });
});
