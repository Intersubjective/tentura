import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/use_case/person_note_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';

import 'mcp_confirmation_pg_fixture.dart';
import 'mcp_tool_error_fixture.dart';

final storedContactReason = matches(
  RegExp(r'\b(contact|email|phone)\b', caseSensitive: false),
);
final privateNoteReason = matches(
  RegExp(r'\bprivate\b.*\bnote\b', caseSensitive: false),
);

Future<String> grantOwner(
  ConfirmationPgFixture harness,
  ConfirmationGrant grant,
) async {
  final rows = await harness.oauth.query(
    'SELECT user_id FROM public.agent_grant WHERE id = @id::uuid',
    {'id': grant.id},
  );
  return rows.single.single! as String;
}

Future<String> importPhantomContact(
  ConfirmationPgFixture harness,
  String owner, {
  String? email,
  String? phone,
  bool keepContacts = true,
}) async {
  final result = await getIt<PhantomCase>().createBatch(
    ownerId: owner,
    contacts: [
      (name: 'Imported contact', emails: [?email], phones: [?phone]),
    ],
    keepContacts: keepContacts,
    clientOpId: null,
  );
  expect(result.refused, isEmpty);
  final id = result.created.single.id;
  addTearDown(
    () => harness.oauth.query(
      'DELETE FROM public.phantom WHERE id = @id',
      {'id': id},
    ),
  );
  if (email != null && !keepContacts) {
    final rows = await harness.oauth.query(
      'SELECT value IS NULL AND match_hmac IS NOT NULL '
      'FROM public.phantom_contact_point '
      "WHERE phantom_id = @id AND kind = 'email'",
      {'id': id},
    );
    expect(
      rows.single.single,
      isTrue,
      reason: 'The email has no plaintext to match',
    );
  }
  return id;
}

Future<void> savePrivateNote(
  String owner,
  PersonSubject subject,
  String body,
) async {
  final notes = getIt<PersonNoteCase>();
  expect(await notes.upsert(owner, subject, body), isTrue);
  addTearDown(() => notes.delete(owner, subject));
}

String expectPrivacyRefusal(
  http.Response response,
  Matcher reason,
  List<String> privateValues,
) {
  final id = expectConfirmationRequired(response);
  final result = confirmationResult(response);
  expect(
    result['isError'],
    isTrue,
    reason: 'The original outward call was refused',
  );
  final summary = toolErrorDetails(result)['summary'];
  expectPrivateMatchReason(summary, reason, privateValues);
  for (final value in privateValues) {
    expect(response.body, isNot(contains(value)));
  }
  return id;
}

void expectPrivateMatchReason(
  Object? message,
  Matcher reason,
  List<String> privateValues,
) {
  expect(message, reason);
  for (final value in privateValues) {
    expect(message, isNot(contains(value)));
  }
}

Future<void> expectOutwardTextUnsent(
  ConfirmationPgFixture harness,
  ConfirmationGrant grant,
  String id,
  String path, {
  String tool = outwardTool,
  List<List<String>> existingEffects = const [],
}) async {
  expect(await harness.effects(), unorderedEquals(existingEffects));
  final operations = await harness.operations(grant, tool);
  final operation = operations.singleWhere((row) => row[0] == id);
  expect(
    operation[1],
    isNot('done'),
    reason: 'The refused text has not been sent',
  );
  await harness.expectPending(grant, id, path, tool: tool);
}
