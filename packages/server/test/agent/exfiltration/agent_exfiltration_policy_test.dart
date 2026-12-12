@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/person_subject.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart';

const _phone = '+15551234567';
const _note =
    'Remember that the courtyard is locked until the caretaker arrives.';
const _discussionPost = 'tentura_discussion_post';
const _requestShare = 'tentura_request_share';
const _outwardTools = {
  _discussionPost: (kind: 'room message', field: 'body'),
  _requestShare: (kind: 'forward note', field: 'notes'),
  'tentura_offer_help': (kind: 'offer message', field: 'message'),
  'tentura_request_update': (kind: 'Request text', field: 'description'),
};

Future<void> main() => ConfirmationPgFixture.register(
  'outward_text',
  (fixture) {
    for (final entry in _outwardTools.entries) {
      final tool = entry.key;
      final kind = entry.value.kind;
      for (final (label, value, reason) in [
        ('a stored contact', _phone, storedContactReason),
        ('a private-note fragment', _fragment(41), privateNoteReason),
      ]) {
        test('$kind sends clean text and refuses $label', () async {
          final harness = fixture();
          final grant = await harness.issue();
          await _seedPrivateText(harness, grant);

          const clean = 'The meeting is tomorrow.';
          expectEffectResult(
            await harness.call(
              grant,
              tool: tool,
              id: 'clean',
              arguments: _arguments(tool, clean),
            ),
          );
          final blocked = await harness.call(
            grant,
            tool: tool,
            arguments: _arguments(tool, 'Please remember: $value.'),
          );
          final id = expectPrivacyRefusal(blocked, reason, [value]);
          await expectOutwardTextUnsent(
            harness,
            grant,
            id,
            'confirm_id',
            tool: tool,
            existingEffects: [
              [tool, clean],
            ],
          );
        });
      }
    }

    test(
      'a 40-character note fragment is allowed and a 41-character one is refused',
      () async {
        final harness = fixture();
        final grant = await harness.issue();
        await _seedPrivateText(harness, grant);

        final allowed = 'Remember: [${_fragment(40)}].';
        expectEffectResult(
          await harness.call(
            grant,
            tool: _discussionPost,
            id: 'forty-characters',
            arguments: _arguments(_discussionPost, allowed),
          ),
        );
        final fragment = _fragment(41);
        final blocked = await harness.call(
          grant,
          tool: _discussionPost,
          arguments: _arguments(_discussionPost, 'Remember: [$fragment].'),
        );
        final id = expectPrivacyRefusal(blocked, privateNoteReason, [fragment]);
        await expectOutwardTextUnsent(
          harness,
          grant,
          id,
          'confirm_id',
          tool: _discussionPost,
          existingEffects: [
            [_discussionPost, allowed],
          ],
        );
      },
    );

    for (final (label, formatted) in [
      ('spaces and dashes', '+1 555-123-4567'),
      ('parentheses and dots', '+1 (555) 123.4567'),
    ]) {
      test('phone formatting with $label preserves the match', () async {
        final harness = fixture();
        final grant = await harness.issue();
        await _seedPrivateText(harness, grant);

        const allowed = 'Call +1 555-123-4568 after lunch.';
        expectEffectResult(
          await harness.call(
            grant,
            tool: _discussionPost,
            id: 'different-number',
            arguments: _arguments(_discussionPost, allowed),
          ),
        );
        final blocked = await harness.call(
          grant,
          tool: _discussionPost,
          arguments: _arguments(
            _discussionPost,
            'Call $formatted after lunch.',
          ),
        );
        final id = expectPrivacyRefusal(blocked, storedContactReason, [
          _phone,
          formatted,
        ]);
        await expectOutwardTextUnsent(
          harness,
          grant,
          id,
          'confirm_id',
          tool: _discussionPost,
          existingEffects: [
            [_discussionPost, allowed],
          ],
        );
      });
    }
  },
  outwardTextFields: {
    for (final entry in _outwardTools.entries) entry.key: entry.value.field,
  },
);

String _fragment(int length) => _note.substring(9, 9 + length);

Map<String, Object?> _arguments(String tool, String text) => {
  _outwardTools[tool]!.field: text,
  if (tool == _requestShare) 'recipients': ['Urecipient'],
};

Future<void> _seedPrivateText(
  ConfirmationPgFixture harness,
  ConfirmationGrant grant,
) async {
  final owner = await grantOwner(harness, grant);
  final phantom = await importPhantomContact(harness, owner, phone: _phone);
  await savePrivateNote(owner, PersonSubject.phantom(phantom), _note);
}
