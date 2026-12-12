@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/pg_test_public_keys.dart';
import 'mcp_confirmation_pg_fixture.dart';
import 'mcp_exfiltration_pg_fixture.dart';

const _email = 'ann@example.com';
const _phone = '+15551234567';
const _note =
    'Remember that the courtyard is locked until the caretaker arrives.';
const _foreignNote =
    'Check whether the library has reserved a room for the evening.';
Future<void> main() => ConfirmationPgFixture.register(
  'outward_privacy',
  (fixture) {
    test(
      'an invitation with a stored email needs approval under the default policy',
      () async {
        final harness = fixture();
        final grant = await harness.issue();
        await importPhantomContact(
          harness,
          await grantOwner(harness, grant),
          email: _email,
        );

        const clean = 'Please join us tomorrow.';
        expectEffectResult(
          await harness.call(
            grant,
            tool: outwardTool,
            id: 'clean',
            target: clean,
          ),
        );

        const text = 'Please write to $_email.';
        final response = await harness.call(
          grant,
          tool: outwardTool,
          target: text,
        );
        final id = expectPrivacyRefusal(response, storedContactReason, [
          _email,
        ]);
        await expectOutwardTextUnsent(
          harness,
          grant,
          id,
          'confirm_id',
          existingEffects: [
            [outwardTool, clean],
          ],
        );

        expectEffectResult(
          await harness.call(
            grant,
            tool: outwardTool,
            id: id,
            target: text,
            confirm: true,
          ),
        );
        expect(
          await harness.effects(),
          unorderedEquals([
            [outwardTool, clean],
            [outwardTool, text],
          ]),
        );
      },
    );

    test(
      'a differently capitalized email matches the stored contact hash',
      () async {
        final harness = fixture();
        final grant = await harness.issue();
        await importPhantomContact(
          harness,
          await grantOwner(harness, grant),
          email: _email,
          keepContacts: false,
        );
        const mixedCase = 'Ann@Example.COM';

        await _expectBlocked(
          harness,
          grant,
          text: 'Write to $mixedCase tomorrow.',
          reason: storedContactReason,
          privateValues: [_email, mixedCase],
        );
      },
    );

    test(
      'a formatted phone number matches the stored contact number',
      () async {
        final harness = fixture();
        final grant = await harness.issue();
        await importPhantomContact(
          harness,
          await grantOwner(harness, grant),
          phone: _phone,
        );
        const formatted = '+1 555-123-4567';

        await _expectBlocked(
          harness,
          grant,
          text: 'Call $formatted after lunch.',
          reason: storedContactReason,
          privateValues: [_phone, formatted],
        );
      },
    );

    test(
      'a private note fragment needs approval only above 40 characters',
      () async {
        final harness = fixture();
        final grant = await harness.issue();
        final owner = await grantOwner(harness, grant);
        final phantom = await importPhantomContact(
          harness,
          owner,
          phone: _phone,
        );
        await savePrivateNote(owner, PersonSubject.phantom(phantom), _note);

        final allowed = <List<String>>[];
        for (final length in [39, 40]) {
          final text = 'Please remember: [${_fragment(_note, length)}].';
          expectEffectResult(
            await harness.call(
              grant,
              tool: outwardTool,
              id: 'fragment-$length',
              target: text,
            ),
          );
          allowed.add([outwardTool, text]);
        }
        expect(await harness.effects(), unorderedEquals(allowed));

        final fragment = _fragment(_note, 41);
        await _expectBlocked(
          harness,
          grant,
          text: 'Please remember: [$fragment].',
          reason: privateNoteReason,
          privateValues: [_note, fragment],
          existingEffects: allowed,
        );
      },
    );

    test(
      'another account’s contact and note do not block an invitation',
      () async {
        final harness = fixture();
        final grant = await harness.issue();
        final owner = await grantOwner(harness, grant);
        final other = generateId('U');
        await harness.oauth.query(
          'INSERT INTO public."user" (id, display_name, public_key) '
          'VALUES (@id, @name, @key)',
          {
            'id': other,
            'name': 'Other account',
            'key': pgTestPublicKey('outwardprivacy', 1),
          },
        );
        addTearDown(
          () => harness.oauth.query(
            'DELETE FROM public."user" WHERE id = @id',
            {'id': other},
          ),
        );
        await importPhantomContact(harness, other, email: _email);
        await savePrivateNote(other, PersonSubject.user(owner), _foreignNote);
        await savePrivateNote(owner, PersonSubject.user(other), _note);

        final foreignText = 'Write to $_email. ${_fragment(_foreignNote, 41)}.';
        expectEffectResult(
          await harness.call(
            grant,
            tool: outwardTool,
            id: 'foreign-data',
            target: foreignText,
          ),
        );
        expect(await harness.effects(), [
          [outwardTool, foreignText],
        ]);

        final ownFragment = _fragment(_note, 41);
        await _expectBlocked(
          harness,
          grant,
          text: 'Please remember: $ownFragment.',
          reason: privateNoteReason,
          privateValues: [_note, ownFragment],
          existingEffects: [
            [outwardTool, foreignText],
          ],
        );
      },
    );

    test('the elicitation form can authorize the same outward text', () async {
      final harness = fixture();
      final grant = await harness.issue();
      await importPhantomContact(
        harness,
        await grantOwner(harness, grant),
        email: _email,
      );
      const text = 'Please write to $_email.';
      final response = await harness.call(
        grant,
        tool: outwardTool,
        target: text,
        revision: currentMcp,
        capabilities: formElicitation,
      );
      final result = confirmationResult(response);
      expect(result, containsPair('resultType', 'input_required'));
      final form = requireJsonMap(result['inputRequests']).entries.single;
      final request = requireJsonMap(form.value);
      expect(request['method'], 'elicitation/create');
      final params = requireJsonMap(request['params']);
      expect(params['mode'], 'form');
      expectPrivateMatchReason(params['message'], storedContactReason, [
        _email,
      ]);
      final state = result['requestState'];
      expect(
        state,
        isA<String>().having((value) => value, 'signed state', isNotEmpty),
      );
      expect(response.body, isNot(contains(_email)));
      await expectOutwardTextUnsent(harness, grant, operationId, 'form');

      expectEffectResult(
        await harness.call(
          grant,
          tool: outwardTool,
          target: text,
          revision: currentMcp,
          capabilities: formElicitation,
          requestState: state! as String,
          inputResponses: {
            form.key: {
              'action': 'accept',
              'content': {'confirm': true},
            },
          },
        ),
      );
      expect(await harness.effects(), [
        [outwardTool, text],
      ]);
    });

    for (final (mode, description) in [
      (
        AgentConfirmMode.none,
        'disabling ordinary confirmations still leaves the privacy override',
      ),
      (
        AgentConfirmMode.allOutward,
        'all-outward confirmation explains the match and writes one effect',
      ),
    ]) {
      test(description, () async {
        final harness = fixture();
        final grant = await harness.issue(mode: mode);
        await importPhantomContact(
          harness,
          await grantOwner(harness, grant),
          email: _email,
        );
        const text = 'Please write to $_email.';
        final response = await harness.call(
          grant,
          tool: outwardTool,
          target: text,
        );
        final id = expectConfirmationRequired(response);
        await expectOutwardTextUnsent(harness, grant, id, 'confirm_id');

        expectEffectResult(
          await harness.call(
            grant,
            tool: outwardTool,
            id: id,
            target: text,
            confirm: true,
          ),
        );
        expect(await harness.effects(), [
          [outwardTool, text],
        ]);
        final row = (await harness.operations(grant, outwardTool)).single;
        expect([row[0], row[1]], [id, 'done']);
        expectPrivacyRefusal(response, storedContactReason, [_email]);
      });
    }
  },
  contactMatchHmacKeys: '1:outward-privacy-test-key',
);

String _fragment(String note, int length) => note.substring(9, 9 + length);

Future<void> _expectBlocked(
  ConfirmationPgFixture harness,
  ConfirmationGrant grant, {
  required String text,
  required Matcher reason,
  required List<String> privateValues,
  List<List<String>> existingEffects = const [],
}) async {
  final response = await harness.call(grant, tool: outwardTool, target: text);
  final id = expectPrivacyRefusal(response, reason, privateValues);
  await expectOutwardTextUnsent(
    harness,
    grant,
    id,
    'confirm_id',
    existingEffects: existingEffects,
  );
}
