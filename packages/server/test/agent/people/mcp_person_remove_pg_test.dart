@Tags(['pg'])
library;

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart'
    show expectConfirmationRequired;
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';

const _tool = 'tentura_person_remove';
const _operation = 'remove-contact';

Future<void> main() => McpPgFixture.register('person_remove', (fixture) {
  group('Removing a phantom through MCP', () {
    late McpPgFixture harness;
    late PeopleReadPgFixture people;
    late String owner;
    late String token;

    setUp(() async {
      harness = fixture();
      people = PeopleReadPgFixture(harness);
      owner = await people.createUser('Field owner');
      token = await people.token(owner, scopes: ['people.write']);
    });

    Future<http.Response> remove(
      String id, {
      String? bearer,
      String operation = _operation,
      bool confirm = false,
    }) => harness.probe.post(
      'tools/call',
      token: bearer ?? token,
      revision: '2025-11-25',
      params: {
        'name': _tool,
        'arguments': {
          'person_id': id,
          'operation_id': operation,
          if (confirm) 'confirm': true,
        },
      },
    );

    Future<List<Object?>> ownersOf(String id) async => [
      for (final row in await harness.oauth.query(
        'SELECT owner_id FROM public.phantom WHERE id = @id',
        {'id': id},
      ))
        row.single,
    ];

    test(
      'removal without confirmation returns an operation ID and keeps the phantom',
      () async {
        final phantom = await people.createPhantom(owner, 'My contact');
        final response = await remove(phantom);
        expect(await ownersOf(phantom), [owner]);
        expect(expectConfirmationRequired(response), _operation);
      },
    );

    test(
      'confirming the same operation hard-deletes the phantom and says it cannot be undone',
      () async {
        final phantom = await people.createPhantom(owner, 'My contact');
        final pending = await remove(phantom);
        expect(await ownersOf(phantom), [owner]);
        final operation = expectConfirmationRequired(pending);
        expect(operation, _operation);

        final response = await remove(
          phantom,
          operation: operation,
          confirm: true,
        );
        expect(
          requireResult(response)['isError'],
          isNot(true),
          reason: response.body,
        );
        expect(
          response.body,
          matches(
            RegExp(
              'can(?:not|.t) be undone|not undoable|(?:removal|deletion) is (?:permanent|irreversible)',
              caseSensitive: false,
            ),
          ),
        );
        expect(await ownersOf(phantom), isEmpty);
      },
    );

    test(
      'a confirmed removal cannot delete a phantom owned by someone else',
      () async {
        final other = await people.createUser('Other owner');
        final phantom = await people.createPhantom(other, 'Other contact');
        // Request the challenge before retrying so a missing confirmation cannot
        // be mistaken for an ownership refusal.
        final pending = await remove(phantom);
        expect(await ownersOf(phantom), [other]);
        final pendingResult = requireResult(pending);
        final challenged =
            (pendingResult['structuredContent'] as JsonObject?)?['code'] ==
            'confirmation_required';
        final operation = challenged
            ? expectConfirmationRequired(pending)
            : _operation;
        final response = await remove(
          phantom,
          operation: operation,
          confirm: true,
        );
        expect(await ownersOf(phantom), [other]);
        final result = requireResult(response);
        expect(result['isError'], isTrue, reason: response.body);
        expect(
          result['structuredContent'],
          containsPair(
            'code',
            allOf(
              isNotEmpty,
              isNot(
                isIn([
                  'confirmation_required',
                  'confirmation_refused',
                  'operation_in_progress',
                  'operation_id_reused',
                ]),
              ),
            ),
          ),
        );
      },
    );

    test(
      'a grant without people.write is challenged and leaves the phantom intact',
      () async {
        final phantom = await people.createPhantom(owner, 'My contact');
        final readOnly = await people.token(owner);
        final response = await remove(phantom, bearer: readOnly, confirm: true);
        expect(await ownersOf(phantom), [owner]);
        requireInsufficientScope(response, 'people.write');
      },
    );
  });
});
