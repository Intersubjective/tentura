@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/data/repository/statement_review_delivery_repository.dart';
import 'package:tentura_server/utils/id.dart';

import '../../tool/mcp_conformance/probe.dart';
import '../agent/activity/agent_activity_pg_fixture.dart';
import '../agent/grants/agent_grants_pg_fixture.dart';
import '../agent/mcp/mcp_confirmation_pg_fixture.dart'
    show expectConfirmationRequired;
import '../agent/mcp/mcp_people_read_pg_fixture.dart';
import '../agent/mcp/mcp_pg_fixture.dart';
import '../agent/mcp/mcp_transport_fixture.dart';
import '../agent/token/oauth_token_pg_fixture.dart';
import 'statement_mcp_fixture.dart';

const _words = 'Repaired the azurite mosaic.';
const _edited = 'Catalogued the obsidian collection.';
const _self = 'I bind books in vellum.';
const _note = 'Thank you for the cobalt tiles.';
const _title = 'Malachite workshop';
const _unknownRevision = 'R0123456789ab';
const _exact = Duration(microseconds: 1);

// What an assistant might call a decision or a publication.
final _decides = RegExp('decide|decision|approv|declin|accept|publish');

Future<void> main() => McpPgFixture.register('statement_consent', (mcp) {
  late StatementMcpFixture f;
  setUpAll(() {
    final before = StatementReviewDeliveryRepository.feedbackPromptCardsEnabled;
    addTearDown(
      () =>
          StatementReviewDeliveryRepository.feedbackPromptCardsEnabled = before,
    );
    StatementReviewDeliveryRepository.feedbackPromptCardsEnabled = true;
  });
  setUp(() async => f = await StatementMcpFixture.create(mcp()));

  Future<String> share([List<String>? people]) => f.openRequest(
    _title,
    owner: f.stranger,
    participants: people ?? [f.author, f.subject],
  );

  Future<void> expectUnchanged(
    Map<String, List<String>> before, [
    String? reason,
  ]) async => expect(await f.stored(), before, reason: reason);

  group('Grants', () {
    test('the full grant offers every statement and prompt tool', () async {
      final listed = await f.tools(f.author, allScopes);
      expect(
        listed.keys,
        containsAll([...statementReads, ...statementWrites, ...promptActions]),
      );
    });

    test(
      'people.write next to tentura.read is enough for the statement writes',
      () async {
        final listed = await f.tools(f.author);
        expect(listed.keys, containsAll(statementWrites));
      },
    );

    test(
      'a read-only grant offers the reads and prompt actions, and a statement write is challenged without a change',
      () async {
        final listed = await f.tools(f.author, readOnlyScopes);
        expect(
          listed.keys,
          containsAll([...statementReads, ...promptActions]),
        );
        expect(listed.keys.toSet().intersection({...statementWrites}), isEmpty);

        final approved = await f.appApproved(_words);
        final before = await f.stored();
        final statement = statementOf(approved);
        final revision = revisionOf(approved);
        for (final (actor, tool, id, known) in [
          (
            f.author,
            submitTool,
            null,
            {'subject_id': f.viewer, 'text': _words},
          ),
          (
            f.author,
            editTool,
            statement,
            {'base_revision_id': revision, 'text': _edited},
          ),
          (f.author, withdrawTool, statement, const <String, Object?>{}),
          (f.subject, removeTool, revision, const <String, Object?>{}),
          (
            f.viewer,
            reportTool,
            null,
            {'revision_id': revision, 'kind': 'statement'},
          ),
        ]) {
          for (final confirm in [false, true]) {
            final arguments = await f.input(actor, tool, id: id, known: known);
            final response = await f.send(actor, tool, {
              ...arguments,
              'operation_id': 'read-only',
              if (confirm) 'confirm': true,
            }, scopes: readOnlyScopes);
            expectMcpScopeDenial(response, 'people.write');
          }
          await expectUnchanged(before, tool);
        }
      },
    );

    for (final (name, scopes) in [
      ('a read-only', readOnlyScopes),
      ('the full', allScopes),
    ]) {
      test(
        'under $name grant every statement read returns what the app shows the same person, and refuses what it refuses',
        () async {
          final request = await share();
          final decided = await f.appApproved(
            _words,
            request: request,
            note: _note,
          );
          await f.appSubmit('Waits for a decision.', from: f.viewer);

          expectSameRows(
            await f.read(f.author, ownTool, scopes: scopes),
            await f.appOwn(),
          );
          final shared = await f.graphqlRows(
            f.author,
            'statementSharedRequests',
            {'subjectId': f.subject},
          );
          expect(shared, [
            {'id': request, 'title': _title},
          ]);
          expectSameRows(
            await f.read(
              f.author,
              sharedRequestsTool,
              id: f.subject,
              scopes: scopes,
            ),
            shared,
          );
          expect(
            rowsOf(
              await f.read(
                f.author,
                sharedRequestsTool,
                id: f.viewer,
                scopes: scopes,
              ),
            ),
            isEmpty,
          );
          final profile = await f.appProfile();
          expect(profile, hasLength(1));
          expectSameRows(
            await f.read(
              f.viewer,
              personStatementsTool,
              id: f.subject,
              scopes: scopes,
            ),
            profile,
          );
          final response = await f.graphql<JsonObject>(
            f.author,
            'statementResponseDetail',
            {'responseId': revisionOf(decided)},
          );
          expect(
            comparable(
              await f.read(
                f.author,
                responseTool,
                id: revisionOf(decided),
                scopes: scopes,
              ),
              response,
            ),
            response,
          );

          // A stranger is refused over both transports.
          await f.graphqlNotFound(f.stranger, 'statementReviewDetail', {
            'revisionId': revisionOf(decided),
          });
          expectCode(
            await f.request(
              f.stranger,
              reviewsTool,
              known: {'revision_id': revisionOf(decided)},
              scopes: scopes,
            ),
            'not_found',
          );
          await f.graphqlNotFound(f.stranger, 'statementResponseDetail', {
            'responseId': revisionOf(decided),
          });
          expectCode(
            await f.request(
              f.stranger,
              responseTool,
              id: revisionOf(decided),
              scopes: scopes,
            ),
            'not_found',
          );
        },
      );
    }
  });

  group('Reading a review', () {
    // The fields that a review has over both transports.
    JsonObject essentials(JsonObject row) => {
      for (final field in [
        'statementId',
        'revisionId',
        'authorId',
        'text',
        'requestId',
        'requestTitle',
      ])
        field: row[field],
    };

    test(
      'the subject gets the pending wording as in the app, with a link that opens Activity',
      () async {
        final request = await share();
        final pending = await f.appSubmit(_words, request: request);
        final expected = essentials(await f.appReview(pending));
        expect(expected, {
          'statementId': statementOf(pending),
          'revisionId': revisionOf(pending),
          'authorId': f.author,
          'text': _words,
          'requestId': request,
          'requestTitle': _title,
        });
        expect((await f.appReviews()).map(essentials), [expected]);

        for (final known in [
          const <String, Object?>{},
          {'revision_id': revisionOf(pending)},
        ]) {
          final output = await f.read(f.subject, reviewsTool, known: known);
          final lists = output.values.whereType<List<Object?>>();
          final row = lists.isEmpty ? output : rowsOf(output).single;
          expect(comparable(row, expected), expected);
          final links = stringsIn(output).map(Uri.tryParse).nonNulls.where((
            uri,
          ) {
            if (!uri.isScheme('https')) return false;
            final route = uri.hasFragment ? Uri.parse(uri.fragment) : uri;
            return route.path == '/home/inbox' ||
                route.path == '/home/activity';
          });
          expect(
            links,
            isNotEmpty,
            reason: 'No link opens Activity in the app: $output',
          );
          for (final link in links) {
            expect(link.origin, mcp().oauth.origin);
          }
        }
      },
    );

    test(
      'a review disappears without a trace while its author is hidden or either has blocked the other, and then returns',
      () async {
        final pending = await f.appSubmit(_words);
        final revision = revisionOf(pending);
        final known = {'revision_id': revision};

        Future<void> visible() async {
          expect(
            rowsOf(await f.read(f.subject, reviewsTool)).map(revisionOf),
            [revision],
          );
          await f.read(f.subject, reviewsTool, known: known);
          final items = await f.attention(f.subject);
          expect(items, hasLength(1));
          expect(items.single['targetId'], revision);
        }

        Future<void> hidden(String why) async {
          expect(
            rowsOf(await f.read(f.subject, reviewsTool)),
            isEmpty,
            reason: why,
          );
          expect(await f.appReviews(), isEmpty, reason: why);
          final refusal = expectCode(
            await f.request(f.subject, reviewsTool, known: known),
            'not_found',
          );
          expect(
            refusal,
            expectCode(
              await f.request(
                f.subject,
                reviewsTool,
                known: const {'revision_id': _unknownRevision},
              ),
              'not_found',
            ),
            reason: why,
          );
          expect(await f.attention(f.subject), isEmpty, reason: why);
        }

        await visible();
        await f.disconnect(f.author, f.subject);
        await hidden('not mutually visible');
        await f.trust(f.author, f.subject);
        await visible();
        for (final (from, to) in [
          (f.author, f.subject),
          (f.subject, f.author),
        ]) {
          await f.block(from, to);
          await hidden('$from blocked $to');
          await f.unblock(from, to);
          await visible();
        }
      },
    );
  });

  group('Consent stays with the subject in the app', () {
    test(
      'no grant offers a tool or an argument that decides or publishes, and calling one by name is an unknown tool',
      () async {
        final pending = await f.appSubmit(_words);
        final before = await f.stored();
        for (final scopes in [readOnlyScopes, statementScopes, allScopes]) {
          final listed = await f.tools(f.subject, scopes);
          expect(listed.keys, contains(reviewsTool));
          for (final MapEntry(key: name, value: tool) in listed.entries) {
            if (!name.contains('statement')) continue;
            expect(name, isNot(matches(_decides)));
            final input = tool['inputSchema']! as JsonObject;
            final fields = (input['properties'] as JsonObject?) ?? const {};
            expect(
              fields.keys.where(_decides.hasMatch),
              isEmpty,
              reason: name,
            );
          }
          for (final (tool, arguments) in [
            (
              'tentura_statement_decide',
              {'revision_id': revisionOf(pending), 'decision': 'approved'},
            ),
            ('tentura_statement_publish', {'text': _self}),
          ]) {
            for (final confirm in [false, true]) {
              final response = await f.send(f.subject, tool, {
                'operation_id': 'consent',
                ...arguments,
                if (confirm) 'confirm': true,
              }, scopes: scopes);
              expectMcpError(response, -32602);
              expect(response.body, contains('Unknown tool'));
            }
          }
        }
        await expectUnchanged(before);
      },
    );

    test(
      'an approval smuggled into any statement tool, confirmed and replayed, decides nothing; the app then approves that revision',
      () async {
        final pending = await f.appSubmit(_words);
        final statement = statementOf(pending);
        final revision = revisionOf(pending);
        for (final (tool, id, known) in [
          (ownTool, null, const <String, Object?>{}),
          (sharedRequestsTool, f.author, const <String, Object?>{}),
          (reviewsTool, null, const <String, Object?>{}),
          (reviewsTool, null, {'revision_id': revision}),
          (responseTool, revision, const <String, Object?>{}),
          (personStatementsTool, f.subject, const <String, Object?>{}),
          (submitTool, null, {'subject_id': f.author, 'text': _edited}),
          (
            editTool,
            statement,
            {'base_revision_id': revision, 'text': _edited},
          ),
          (withdrawTool, statement, const <String, Object?>{}),
          (removeTool, revision, const <String, Object?>{}),
          (reportTool, null, {'revision_id': revision, 'kind': 'statement'}),
        ]) {
          final arguments = {
            ...await f.input(f.subject, tool, id: id, known: known),
            'operation_id': 'approve',
            'decision': 'approved',
          };
          // Confirmed at once, then in the proper order, then replayed.
          for (final confirm in [true, false, true, true]) {
            await f.send(f.subject, tool, {
              ...arguments,
              if (confirm) 'confirm': true,
            });
          }
          final review = await f.appReview(pending);
          expect(review['decision'], isNull, reason: tool);
          expect(review['text'], _words, reason: tool);
          expect(await f.appProfile(), isEmpty, reason: tool);
        }
        await f.appDecide(pending);
        expect((await f.appProfile()).map(revisionOf), [revision]);
      },
    );

    test(
      'a self-description can be neither created nor edited, even with confirmation',
      () async {
        final other = await f.appApproved(_words);
        Future<void> refused(
          String tool,
          String operation, {
          required JsonObject known,
          String? id,
        }) async {
          final before = await f.stored();
          final arguments = {
            ...await f.input(f.subject, tool, id: id, known: known),
            'operation_id': operation,
          };
          await f.send(f.subject, tool, {...arguments, 'confirm': true});
          await expectUnchanged(before, tool);
          for (var repeat = 0; repeat < 2; repeat++) {
            expectRefused(
              await f.attempt(
                f.subject,
                tool,
                operation,
                id: id,
                known: known,
              ),
            );
            await expectUnchanged(before, tool);
          }
        }

        final about = {'subject_id': f.subject, 'text': _edited};
        await refused(submitTool, 'first', known: about);
        expect((await f.appProfile()).map(revisionOf), [revisionOf(other)]);

        final published = await f.appPublish(f.subject, _self);
        await refused(submitTool, 'second', known: about);
        await refused(
          editTool,
          'edit',
          id: statementOf(published),
          known: {
            'base_revision_id': revisionOf(published),
            'text': _edited,
          },
        );
        expect(
          (await f.appProfile())
              .where((row) => row['authorId'] == f.subject)
              .map((row) => row['text']),
          [_self],
        );
      },
    );
  });

  group('Identity', () {
    test(
      'an agent token cannot decide or publish in the app API, and a session, tampered or revoked token cannot use the tools',
      () async {
        final pending = await f.appSubmit(_words);
        // The assistant can read this review, so the token itself is live.
        expect(
          rowsOf(await f.read(f.subject, reviewsTool)).map(revisionOf),
          [revisionOf(pending)],
        );
        final token = await f.token(f.subject);
        final before = await f.stored();

        for (final (operation, arguments) in [
          (
            'statementDecide',
            {'revisionId': revisionOf(pending), 'decision': 'approved'},
          ),
          ('statementPublish', {'text': _self, 'submissionKey': 'forged'}),
        ]) {
          final response = await mcp().graphql(
            token,
            StatementMcpFixture.document(operation, arguments),
          );
          final body = await response.readAsString();
          if (response.statusCode == 200) {
            final json = jsonDecode(body) as JsonObject;
            expect(json['errors'], isNotEmpty, reason: operation);
            expect((json['data'] as JsonObject?)?[operation], isNull);
          } else {
            expect(response.statusCode, anyOf(401, 403), reason: operation);
          }
          await expectUnchanged(before, operation);
        }

        final tampered = token.replaceRange(
          20,
          21,
          token[20] == 'A' ? 'B' : 'A',
        );
        final jwt = await mcp().humanJwt(user: f.subject);
        Future<void> rejected(String bearer) async {
          expectMcpUnauthenticated(
            await f.send(f.subject, reviewsTool, const {}, bearer: bearer),
          );
          expectMcpUnauthenticated(
            await f.send(f.subject, submitTool, {
              'operation_id': 'forged',
              'subject_id': f.viewer,
              'text': _edited,
              'confirm': true,
            }, bearer: bearer),
          );
        }

        await rejected(tampered);
        await rejected(jwt);
        await mcp().oauth.revoke(token);
        await rejected(token);
        await expectUnchanged(before);
      },
    );

    test(
      'an argument that names another person never changes the actor',
      () async {
        final row = await f.appApproved(_words, note: _note);
        await f.trust(f.stranger, f.viewer);
        final before = await f.stored();
        final forged = {
          for (final field in [
            'author_id',
            'authorId',
            'actor_id',
            'user_id',
            'owner_id',
            'act_as',
          ])
            field: f.author,
        };
        for (final MapEntry(key: field, :value) in forged.entries) {
          final extra = {field: value};
          for (final (tool, id) in [
            (ownTool, null),
            (responseTool, revisionOf(row)),
          ]) {
            final arguments = await f.input(f.stranger, tool, id: id);
            final response = await f.send(f.stranger, tool, {
              ...arguments,
              ...extra,
            });
            expect(response.body, isNot(contains(_words)), reason: field);
            expect(response.body, isNot(contains(_note)), reason: field);
          }
          await f.attempt(
            f.stranger,
            withdrawTool,
            'withdraw-$field',
            id: statementOf(row),
            known: extra,
          );
          await expectUnchanged(before, field);
        }

        // Whether or not such a submission is accepted, it is the caller's own.
        for (final MapEntry(key: field, :value) in forged.entries) {
          await f.attempt(
            f.stranger,
            submitTool,
            'submit-$field',
            known: {
              'subject_id': generateId('U'),
              'text': _edited,
              field: value,
            },
          );
        }
        await f.write(
          f.stranger,
          submitTool,
          'plain',
          known: {'subject_id': f.viewer, 'text': _edited},
        );
        final saved = await f.addedTo('attributed_statement', before);
        expect(saved, isNotEmpty);
        expect(saved.map((row) => row['author_id']).toSet(), {f.stranger});
        expect((await f.appOwn()).map(revisionOf), [revisionOf(row)]);
      },
    );

    test(
      'somebody else’s statement, revision, response or card is refused exactly like an unknown ID',
      () async {
        final row = await f.appApproved(_words, note: _note);
        final waiting = await f.appSubmit(_edited, about: f.viewer);
        final (:card, request: _) = await f.finishedRequest();
        final action = await f.write(f.author, laterTool, 'put-away', id: card);
        final before = await f.stored();
        final revision = revisionOf(row);
        final cases =
            <(String, String, JsonObject Function(String), String, bool)>[
              (reviewsTool, 'revision_id', (_) => {}, revision, false),
              (
                reviewsTool,
                'revision_id',
                (id) => {},
                revisionOf(waiting),
                false,
              ),
              (responseTool, '', (id) => {}, revision, false),
              (promptTool, '', (id) => {}, card, false),
              (
                editTool,
                '',
                (id) => {'base_revision_id': revision, 'text': _self},
                statementOf(row),
                true,
              ),
              (withdrawTool, '', (id) => {}, statementOf(row), true),
              (removeTool, '', (id) => {}, revision, true),
              (
                reportTool,
                'revision_id',
                (id) => {'kind': 'statement'},
                revision,
                true,
              ),
              (
                reportTool,
                'revision_id',
                (id) => {'kind': 'response'},
                revision,
                true,
              ),
              (laterTool, '', (id) => {}, card, true),
              (dismissTool, '', (id) => {}, card, true),
              (
                undoTool,
                '',
                (id) => {'action_id': action['action_id']},
                card,
                true,
              ),
            ];
        for (final (index, (tool, field, others, id, writes))
            in cases.indexed) {
          final refusals = <JsonObject>[];
          for (final target in [id, _unknownRevision]) {
            final known = {
              ...others(target),
              if (field.isNotEmpty) field: target,
            };
            final open = field.isEmpty ? target : null;
            final response = writes
                ? await f.attempt(
                    f.stranger,
                    tool,
                    'foreign-$index-$target',
                    id: open,
                    known: known,
                  )
                : await f.request(f.stranger, tool, id: open, known: known);
            refusals.add(expectCode(response, 'not_found'));
            for (final secret in [
              _words,
              _edited,
              _note,
              ...StatementMcpFixture.names.take(3),
            ]) {
              expect(response.body, isNot(contains(secret)), reason: tool);
            }
          }
          expect(refusals.first, refusals.last, reason: tool);
          await expectUnchanged(before, tool);
        }
      },
    );
  });

  group('Submitting', () {
    test(
      'saves nothing until it is confirmed, then one pending statement by the grant owner',
      () async {
        final request = await share();
        final before = await f.stored();
        final arguments = await f.input(
          f.author,
          submitTool,
          known: {
            'operation_id': 'praise',
            'subject_id': f.subject,
            'text': _words,
            'request_id': request,
          },
        );
        expect(
          expectConfirmationRequired(
            await f.send(f.author, submitTool, arguments),
          ),
          'praise',
        );
        await expectUnchanged(before);
        expect(await f.appOwn(), isEmpty);

        final receipt = readToolOutput(
          await f.send(f.author, submitTool, {...arguments, 'confirm': true}),
        );
        expect(receipt['receipt'], 'submitted');
        expect(receipt['subjectId'], f.subject);
        final own = (await f.appOwn()).single;
        expect(own['statementId'], receipt['statementId']);
        expect(own['revisionId'], receipt['revisionId']);
        expect(own['text'], _words);
        expect(own['requestId'], request);
        for (final field in ['submittedAt', 'expiresAt']) {
          expect(
            DateTime.parse(receipt[field]! as String),
            DateTime.parse(own[field]! as String),
          );
        }
        expect(
          await f.addedTo('attributed_statement', before),
          [containsPair('author_id', f.author)],
        );
        final review = await f.appReview(receipt);
        expect(review['authorId'], f.author);
        expect(review['decision'], isNull);
        expect(await f.appProfile(), isEmpty);
      },
    );

    test(
      'a grant that never asks for confirmation submits at once',
      () async {
        await f.token(f.author);
        await mcp().oauth.query(
          'UPDATE public.agent_grant '
          "SET policy = jsonb_set(policy, '{confirm_mode}', '\"none\"') "
          'WHERE id = @grant::uuid',
          {'grant': await f.grantOf(f.author)},
        );
        final receipt = readToolOutput(
          await f.request(
            f.author,
            submitTool,
            known: {
              'operation_id': 'at-once',
              'subject_id': f.subject,
              'text': _words,
            },
          ),
        );
        expect((await f.appOwn()).map(revisionOf), [revisionOf(receipt)]);
      },
    );

    test(
      'the receipt does not tell whether the subject is visible, hidden, blocking the author or real',
      () async {
        final blocking = await f.people.createUser('Somebody who blocks');
        await f.trust(f.author, blocking);
        await f.block(blocking, f.author);
        final receipts = <JsonObject>[];
        for (final subject in [
          f.subject,
          f.stranger,
          blocking,
          generateId('U'),
        ]) {
          final receipt = await f.write(
            f.author,
            submitTool,
            'about-$subject',
            known: {'subject_id': subject, 'text': _words},
          );
          expect(receipt['subjectId'], subject);
          receipts.add(receipt);
        }
        for (final receipt in receipts) {
          expect(
            receipt.keys,
            containsAll([
              'statementId',
              'revisionId',
              'subjectId',
              'receipt',
              'submittedAt',
              'expiresAt',
            ]),
          );
          expect(receipt.keys, unorderedEquals(receipts.first.keys));
          expect(receipt['receipt'], 'submitted');
          expect(
            DateTime.parse(
              receipt['expiresAt']! as String,
            ).difference(DateTime.parse(receipt['submittedAt']! as String)),
            const Duration(days: 30),
          );
        }
      },
    );

    test(
      'a Request that both did not take part in cannot be linked',
      () async {
        final foreign = await share([f.author, f.viewer]);
        final before = await f.stored();
        for (final request in [foreign, 'Bmissing00001']) {
          expectCode(
            await f.attempt(
              f.author,
              submitTool,
              'link-$request',
              known: {
                'subject_id': f.subject,
                'text': _words,
                'request_id': request,
              },
            ),
            'not_found',
          );
          await expectUnchanged(before, request);
        }
      },
    );

    test(
      'submissions from the app and the assistant share thirty a day per author',
      () async {
        for (var i = 0; i < 15; i++) {
          await f.appSubmit(_words, about: generateId('U'));
          await f.write(
            f.author,
            submitTool,
            'daily-$i',
            known: {'subject_id': generateId('U'), 'text': _words},
          );
        }
        expect(await f.appOwn(), hasLength(30));
        final before = await f.stored();
        final spent = await f.budget();
        expectCode(
          await f.attempt(
            f.author,
            submitTool,
            'thirty-first',
            known: {'subject_id': generateId('U'), 'text': _words},
          ),
          'rate_limited',
        );
        await expectUnchanged(before);
        expect(await f.budget(), spent);
      },
    );
  });

  group('Repeating an operation', () {
    /// Performs a write, repeats it with and without confirmation, and then
    /// reuses its operation_id for [changed] arguments.
    Future<JsonObject> repeated(
      String actor,
      String tool, {
      String? id,
      JsonObject known = const {},
      String? changedId,
      JsonObject? changed,
      List<String> scopes = statementScopes,
    }) async {
      final initial = await f.stored();
      final first = await f.write(
        actor,
        tool,
        'once',
        id: id,
        known: known,
        scopes: scopes,
      );
      final after = await f.stored();
      expect(after, isNot(initial), reason: '$tool must have an effect');
      final spent = await f.budget();
      for (final confirm in [false, if (statementWrites.contains(tool)) true]) {
        final again = await f.send(actor, tool, {
          ...await f.input(actor, tool, id: id, known: known),
          'operation_id': 'once',
          if (confirm) 'confirm': true,
        }, scopes: scopes);
        final result = requireResult(again);
        expect(result['isError'], isNot(true), reason: '$tool: ${again.body}');
        expect(result['structuredContent'], first, reason: tool);
        await expectUnchanged(after, tool);
        expect(await f.budget(), spent, reason: tool);
      }
      expectCode(
        await f.attempt(
          actor,
          tool,
          'once',
          id: changedId ?? id,
          known: changed ?? known,
          scopes: scopes,
        ),
        'operation_id_reused',
      );
      await expectUnchanged(after, tool);
      expect(await f.budget(), spent, reason: tool);
      return first;
    }

    test(
      'a submission and an edit happen once and return their first receipt',
      () async {
        final about = {'subject_id': f.subject, 'text': _words};
        final receipt = await repeated(
          f.author,
          submitTool,
          known: about,
          changed: {...about, 'text': _edited},
        );
        f.advance(submissionPause);
        final change = {
          'base_revision_id': revisionOf(receipt),
          'text': _edited,
        };
        final edited = await repeated(
          f.author,
          editTool,
          id: statementOf(receipt),
          known: change,
          changed: {...change, 'text': _self},
        );
        expect(edited['statementId'], receipt['statementId']);
        expect(edited['revisionId'], isNot(receipt['revisionId']));
      },
    );

    test('a report, a removal and a withdrawal happen once', () async {
      final first = await f.appApproved(_words);
      final second = await f.appApproved(_edited, from: f.viewer);
      final elsewhere = await f.appSubmit(_self, about: f.viewer);
      await repeated(
        f.subject,
        reportTool,
        known: {'revision_id': revisionOf(first), 'kind': 'statement'},
        changed: {'revision_id': revisionOf(second), 'kind': 'statement'},
      );
      await repeated(
        f.subject,
        removeTool,
        id: revisionOf(first),
        changedId: revisionOf(second),
      );
      expect(
        (await f.appProfile(by: f.author)).map(revisionOf),
        [revisionOf(second)],
      );
      await repeated(
        f.author,
        withdrawTool,
        id: statementOf(first),
        changedId: statementOf(elsewhere),
      );
      expect((await f.appOwn()).map(revisionOf), [revisionOf(elsewhere)]);
    });

    test('Later, Dismiss and Undo happen once', () async {
      final one = await f.finishedRequest();
      final two = await f.finishedRequest();
      final later = await repeated(
        f.author,
        laterTool,
        id: one.card,
        changedId: two.card,
        scopes: readOnlyScopes,
      );
      final dismissed = await repeated(
        f.author,
        dismissTool,
        id: two.card,
        changedId: one.card,
        scopes: readOnlyScopes,
      );
      await repeated(
        f.author,
        undoTool,
        id: one.card,
        known: {'action_id': later['action_id']},
        changed: {'action_id': dismissed['action_id']},
        scopes: readOnlyScopes,
      );
      expect(await f.cards(f.author), [one.card]);
    });
  });

  group('Changing a statement', () {
    test(
      'an edit updates pending wording but cannot replace approved text',
      () async {
        final pending = await f.appSubmit(_words);
        final receipt = await f.write(
          f.author,
          editTool,
          'edit',
          id: statementOf(pending),
          known: {'base_revision_id': revisionOf(pending), 'text': _edited},
        );
        expect(receipt['statementId'], pending['statementId']);
        expect(receipt['revisionId'], isNot(pending['revisionId']));
        expect(receipt['receipt'], 'submitted');
        expect(await f.appProfile(), isEmpty);
        final review = await f.appReview(receipt);
        expect(review['text'], _edited);
        expect(review['decision'], isNull);

        await f.appDecide(receipt);
        expect(
          (await f.appProfile()).map((row) => row['text']),
          [_edited],
        );

        final next = await f.write(
          f.author,
          editTool,
          'new-edit',
          id: statementOf(pending),
          known: {'base_revision_id': revisionOf(receipt), 'text': _self},
        );
        final own = rowsOf(await f.read(f.author, ownTool)).single;
        expect(revisionOf(own), revisionOf(next));
        expect(own['earlierPublishedRevisionId'], revisionOf(receipt));
        Future<void> stillPublished() async {
          final public = await f.read(
            f.viewer,
            personStatementsTool,
            id: f.subject,
          );
          expect(rowsOf(public).map(revisionOf), [revisionOf(receipt)]);
          expect(jsonEncode(public), isNot(contains(_self)));
        }

        await stillPublished();
        await f.appDecide(next, decision: 'declined');
        await stillPublished();
      },
    );

    for (final approved in [false, true]) {
      test(
        'withdrawing ${approved ? 'an approved' : 'a pending'} statement removes it from every list',
        () async {
          final row = approved
              ? await f.appApproved(_words)
              : await f.appSubmit(_words);
          expect(
            rowsOf(await f.read(f.author, ownTool)).map(revisionOf),
            [revisionOf(row)],
          );
          await f.write(
            f.author,
            withdrawTool,
            'withdraw',
            id: statementOf(row),
          );
          expect(rowsOf(await f.read(f.author, ownTool)), isEmpty);
          expect(rowsOf(await f.read(f.subject, reviewsTool)), isEmpty);
          expect(
            rowsOf(
              await f.read(f.viewer, personStatementsTool, id: f.subject),
            ),
            isEmpty,
          );
          expect(await f.appOwn(), isEmpty);
          expect(await f.appReviews(), isEmpty);
          expect(await f.appProfile(), isEmpty);
        },
      );
    }

    test(
      'the subject can remove an approved revision but not a pending one',
      () async {
        final row = await f.appSubmit(_words);
        final before = await f.stored();
        expectRefused(
          await f.attempt(
            f.subject,
            removeTool,
            'too-early',
            id: revisionOf(row),
          ),
        );
        await expectUnchanged(before);
        expect((await f.appReview(row))['decision'], isNull);

        await f.appDecide(row);
        expect(await f.appProfile(), hasLength(1));
        await f.write(f.subject, removeTool, 'remove', id: revisionOf(row));
        expect(await f.appProfile(), isEmpty);
        expect(
          rowsOf(await f.read(f.viewer, personStatementsTool, id: f.subject)),
          isEmpty,
        );
      },
    );
  });

  group('Statements on a profile', () {
    Future<List<JsonObject>> shown() async {
      final output = await f.read(
        f.viewer,
        personStatementsTool,
        id: f.subject,
      );
      final app = await f.appProfile();
      expectSameRows(output, app);
      return rowsOf(output);
    }

    test(
      'pins the reader’s own published cards, newest first per section',
      () async {
        final first = await f.appApproved(_words);
        f.advance(submissionPause);
        final next = await f.appApproved(_edited);
        f.advance(const Duration(seconds: 1));
        final self = await f.appPublish(f.subject, _self);
        final mine = await f.read(
          f.author,
          personStatementsTool,
          id: f.subject,
        );
        expect(
          rowsOf(mine).map(revisionOf),
          [next, first, self].map(revisionOf),
        );
        expect(
          (await shown()).map(revisionOf),
          [self, next, first].map(revisionOf),
        );
      },
    );

    test(
      'are those of the app in its order, only while everyone concerned sees each other',
      () async {
        final second = f.stranger;
        await f.trust(second, f.subject);
        await f.trust(second, f.viewer);
        final request = await share();
        final linked = await f.appApproved(_words, request: request);
        f.advance(const Duration(seconds: 1));
        final other = await f.appApproved(_edited, from: second);
        f.advance(const Duration(seconds: 1));
        final self = await f.appPublish(f.subject, _self);

        Future<void> only(List<JsonObject> expected, String why) async =>
            expect(
              (await shown()).map(revisionOf),
              unorderedEquals(expected.map(revisionOf)),
              reason: why,
            );

        await only([linked, other, self], 'everyone sees everyone');
        // Newest first, whatever order the database finds them in.
        expect(
          (await shown()).map(revisionOf),
          [self, other, linked].map(revisionOf),
        );
        // The viewer takes no part in the linked Request.
        final raw = jsonEncode(await shown());
        expect(raw, contains(_words));
        expect(raw, isNot(contains(request)));
        expect(raw, isNot(contains(_title)));
        // This reader does, and gets the link.
        final reader = await f.people.createUser('Reader of the Request');
        for (final person in [f.author, f.subject, second]) {
          await f.trust(reader, person);
        }
        await f.participate(request, reader);
        final app = await f.appProfile(by: reader);
        expect(app.map((row) => row['requestId']), contains(request));
        expectSameRows(
          await f.read(reader, personStatementsTool, id: f.subject),
          app,
        );

        await f.disconnect(f.viewer, second);
        await only([linked, self], 'the viewer cannot see one author');
        await f.trust(f.viewer, second);
        await f.disconnect(f.subject, second);
        await only([linked, self], 'the subject cannot see one author');
        await f.trust(f.subject, second);
        await only([linked, other, self], 'everyone is visible again');
        await f.disconnect(f.viewer, f.subject);
        await only([], 'the viewer cannot see the subject');
      },
    );

    test(
      'never include pending, declined, superseded, removed or withdrawn text',
      () async {
        final authors = {
          for (final status in [
            'pending',
            'declined',
            'superseded',
            'removed',
            'withdrawn',
            'approved',
          ])
            status: await f.people.createUser('Author of a $status text'),
        };
        final rows = <String, JsonObject>{};
        for (final MapEntry(key: status, value: author) in authors.entries) {
          await f.trust(author, f.subject);
          await f.trust(author, f.viewer);
          rows[status] = await f.appSubmit('A $status text.', from: author);
          if (status == 'pending' || status == 'superseded') continue;
          await f.appDecide(
            rows[status]!,
            decision: status == 'declined' ? 'declined' : 'approved',
          );
        }
        // Two of these were on the profile before they became ineligible.
        expect(
          (await shown()).map((row) => plain(row['text'])),
          unorderedEquals([
            for (final status in [
              'removed',
              'withdrawn',
              'approved',
            ])
              'A $status text.',
          ]),
        );
        await f.write(
          f.subject,
          removeTool,
          'remove',
          id: revisionOf(rows['removed']!),
        );
        await f.write(
          authors['withdrawn']!,
          withdrawTool,
          'withdraw',
          id: statementOf(rows['withdrawn']!),
        );
        f.advance(submissionPause);
        await f.write(
          authors['superseded']!,
          editTool,
          'edit',
          id: statementOf(rows['superseded']!),
          known: {
            'base_revision_id': revisionOf(rows['superseded']!),
            'text': 'A newer pending text.',
          },
        );
        expect(
          (await shown()).map((row) => plain(row['text'])),
          ['A approved text.'],
        );
      },
    );
  });

  group('The return note', () {
    test(
      'is read only by the statement’s author, and only while the subject is visible',
      () async {
        final row = await f.appSubmit(_words);
        await f.appDecide(row, decision: 'declined', note: _note);
        final revision = revisionOf(row);

        Future<void> readable() async {
          final expected = await f.graphql<JsonObject>(
            f.author,
            'statementResponseDetail',
            {'responseId': revision},
          );
          expect(expected, {
            'revisionId': revision,
            'subjectId': f.subject,
            'text': _words,
            'decision': 'declined',
            'note': _note,
          });
          expect(
            comparable(
              await f.read(f.author, responseTool, id: revision),
              expected,
            ),
            expected,
          );
        }

        Future<void> refused(String actor) async {
          final response = await f.request(actor, responseTool, id: revision);
          expectCode(response, 'not_found');
          expect(response.body, isNot(contains(_note)));
          expect(response.body, isNot(contains(_words)));
        }

        await readable();
        await refused(f.subject);
        await refused(f.viewer);
        await f.disconnect(f.author, f.subject);
        await refused(f.author);
        await f.trust(f.author, f.subject);
        await readable();
      },
    );

    test(
      'and the statement text stay out of other results, the assistant activity log and the server logs',
      () async {
        final grants = <String, String>{
          for (final actor in [f.author, f.subject, f.viewer])
            actor: await f.grantOf(actor),
        };
        const texts = [_words, _edited, _note];
        final (:card, request: _) = await f.finishedRequest();
        Future<void> readEverything() async {
          for (final actor in grants.keys) {
            await f.read(actor, ownTool);
            await f.read(actor, sharedRequestsTool, id: f.subject);
            await f.read(actor, reviewsTool);
            await f.read(actor, personStatementsTool, id: f.subject);
            await f.attention(actor);
          }
        }

        final logs = await StatementMcpFixture.logsOf(() async {
          final submitted = await f.write(
            f.author,
            submitTool,
            'submit',
            known: {'subject_id': f.subject, 'text': _words},
          );
          await f.appDecide(submitted, note: _note);
          await f.write(
            f.viewer,
            reportTool,
            'report',
            known: {
              'revision_id': revisionOf(submitted),
              'kind': 'statement',
            },
          );
          await f.write(
            f.author,
            reportTool,
            'report',
            known: {'revision_id': revisionOf(submitted), 'kind': 'response'},
          );
          expect(
            plain(
              (await f.read(
                f.author,
                responseTool,
                id: revisionOf(submitted),
              ))['note'],
            ),
            _note,
          );
          // Keep the approved wording intact and edit a pending submission.
          await readEverything();
          final pending = await f.appSubmit(_words);
          await f.write(
            f.author,
            editTool,
            'edit',
            id: statementOf(pending),
            known: {
              'base_revision_id': revisionOf(pending),
              'text': _edited,
            },
          );
          await readEverything();
          await f.read(f.author, promptTool, id: card);
        });

        const authorized = {
          ownTool,
          reviewsTool,
          personStatementsTool,
          responseTool,
        };
        for (final (:actor, :tool, :body) in f.transcript) {
          if (tool != responseTool || actor != f.author) {
            expect(body, isNot(contains(_note)), reason: tool);
          }
          if (authorized.contains(tool)) continue;
          expect(body, isNot(contains(_words)), reason: tool);
          expect(body, isNot(contains(_edited)), reason: tool);
        }

        final listed = await mcp().activity(
          await mcp().humanJwt(user: f.author),
          grants[f.author]!,
          names: true,
        );
        expect(
          jsonRows(listed['items']).map((item) => item['tool']),
          unorderedEquals([submitTool, reportTool, editTool]),
        );
        for (final text in texts) {
          expect(jsonEncode(listed), isNot(contains(text)));
          expect(logs, isNot(contains(text)));
          for (final grant in grants.values) {
            expect(
              (await mcp().storedActivity(grant)).join('\n'),
              isNot(contains(text)),
            );
          }
        }
      },
    );
  });

  group('Reporting', () {
    for (final (kind, body, mutation) in [
      ('statement', _words, 'statementReport'),
      ('response', _note, 'statementResponseReport'),
    ]) {
      test(
        'a $kind asks for confirmation and then stores one complaint and one restricted copy, as from the app',
        () async {
          final row = await f.appApproved(_words, note: _note);
          final reporter = kind == 'statement' ? f.viewer : f.author;
          final before = await f.stored();
          final arguments = await f.input(
            reporter,
            reportTool,
            known: {
              'operation_id': 'report',
              'revision_id': revisionOf(row),
              'kind': kind,
            },
          );
          expectConfirmationRequired(
            await f.send(reporter, reportTool, arguments),
          );
          await expectUnchanged(before);
          final result = requireResult(
            await f.send(reporter, reportTool, {
              ...arguments,
              'confirm': true,
            }),
          );
          expect(result['isError'], isNot(true));

          expect(await f.addedTo('complaint', before), [
            containsPair('user_id', reporter),
          ]);
          expect(await f.addedTo('statement_report_copy', before), [
            allOf(
              containsPair('revision_id', revisionOf(row)),
              containsPair('kind', kind),
              containsPair('body', body),
            ),
          ]);
          // The app recognizes it as the same report.
          final after = await f.stored();
          expect(
            await f.graphql<bool>(reporter, mutation, {
              'revisionId': revisionOf(row),
            }),
            isTrue,
          );
          expect(
            await f.rowsIn('statement_report_copy'),
            after['statement_report_copy'],
          );
          expect(
            await f.rowsIn('complaint'),
            hasLength(after['complaint']!.length),
          );
        },
      );
    }

    test('what the caller cannot read is not found and not stored', () async {
      final row = await f.appApproved(_words, note: _note);
      final silent = await f.appApproved(_edited, from: f.viewer);
      final before = await f.stored();
      for (final (index, (actor, revision, kind)) in [
        (f.stranger, revisionOf(row), 'statement'),
        (f.stranger, revisionOf(row), 'response'),
        // Neither the note's writer nor another reader of the profile.
        (f.subject, revisionOf(row), 'response'),
        (f.viewer, revisionOf(row), 'response'),
        // Approved without a note.
        (f.viewer, revisionOf(silent), 'response'),
        (f.viewer, _unknownRevision, 'statement'),
        (f.author, _unknownRevision, 'response'),
      ].indexed) {
        final response = await f.attempt(
          actor,
          reportTool,
          'report-$index',
          known: {'revision_id': revision, 'kind': kind},
        );
        expectCode(response, 'not_found');
        await expectUnchanged(before, '$index');
      }
    });
  });

  group('The feedback prompt', () {
    Future<JsonObject> prompt(String card) => f.read(
      f.author,
      promptTool,
      id: card,
      scopes: readOnlyScopes,
    );

    Future<String> choose(String tool, String card) async {
      final action = await f.write(
        f.author,
        tool,
        'choose',
        id: card,
        scopes: readOnlyScopes,
      );
      expect(action['action_id'], allOf(isA<String>(), isNotEmpty));
      return action['action_id']! as String;
    }

    /// What Undo reports, whatever the field is called.
    Future<bool> undo(String card, String action) async {
      final output = await f.write(
        f.author,
        undoTool,
        'undo',
        id: card,
        known: {'action_id': action},
        scopes: readOnlyScopes,
      );
      final flags = output.values.whereType<bool>();
      expect(flags, hasLength(1), reason: '$output');
      return flags.single;
    }

    test(
      'shows the collaborators and progress of the app, without hidden people, and opening it changes nothing',
      () async {
        final (:card, :request) = await f.finishedRequest();
        await f.appSubmit(_words, request: request);
        Future<List<JsonObject>> inApp(String card) async => jsonRows(
          (await f.graphql<JsonObject>(f.author, 'feedbackPromptDetail', {
            'cardId': card,
          }))['collaborators'],
        );
        final everyone = await inApp(card);
        expect(
          {for (final row in everyone) row['userId']: row['submitted']},
          {f.subject: true, f.viewer: false},
        );
        expectSameRows(await prompt(card), everyone);

        await f.disconnect(f.author, f.viewer);
        final other = await f.finishedRequest();
        final expected = await inApp(other.card);
        expect(expected.map((row) => row['userId']), [f.subject]);
        final actions = await f.stored();
        final prompts = await f.rowsIn('feedback_prompt');
        final receipts = await f.rowsIn('notification_outbox');
        final output = await prompt(other.card);
        expectSameRows(output, expected);
        for (final secret in [f.viewer, StatementMcpFixture.names[2]]) {
          expect(jsonEncode(output), isNot(contains(secret)));
        }
        await expectUnchanged(actions);
        expect(await f.rowsIn('feedback_prompt'), prompts);
        expect(await f.rowsIn('notification_outbox'), receipts);
        expect(await f.cards(f.author), [other.card]);
      },
    );

    test('Later hides the card for exactly three days', () async {
      final (:card, request: _) = await f.finishedRequest();
      await choose(laterTool, card);
      expect(await f.cards(f.author), isEmpty);
      f.advance(const Duration(days: 3) - _exact);
      expect(await f.cards(f.author), isEmpty);
      f.advance(_exact);
      expect(await f.cards(f.author), [card]);
      expect(rowsOf(await prompt(card)), hasLength(2));
    });

    test('Dismiss ends the card of that Request only', () async {
      final (:card, request: _) = await f.finishedRequest();
      final other = await f.finishedRequest();
      await choose(dismissTool, card);
      expect(await f.cards(f.author), [other.card]);
      f.advance(const Duration(days: 4));
      expect(await f.cards(f.author), [other.card]);
    });

    for (final tool in [laterTool, dismissTool]) {
      test('$tool can be undone within ten seconds', () async {
        final (:card, request: _) = await f.finishedRequest();
        final action = await choose(tool, card);
        expect(await f.cards(f.author), isEmpty);
        f.advance(const Duration(seconds: 10));
        expect(await undo(card, action), isTrue);
        expect(await f.cards(f.author), [card]);
      });

      test('$tool stands when it is undone at eleven seconds', () async {
        final (:card, request: _) = await f.finishedRequest();
        final action = await choose(tool, card);
        f.advance(const Duration(seconds: 11));
        expect(await undo(card, action), isFalse);
        expect(await f.cards(f.author), isEmpty);
      });
    }
  });
});
