@Tags(['pg', 'multi-connection'])
library;

import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request;
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/env.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/link_proposal_confirm.dart';
import '../../../support/pg_notification_recorder.dart';
import '../../../support/pg_test_public_keys.dart';
import '../../../support/session_database_di_harness.dart';

const _owner = 'U1a117e000021';
const _contact = 'U1a117e000022';
const _other = 'U1a117e000023';
const _person = 'PH000000000021';
const _name = 'Anna K.';
const _origin = 'http://127.0.0.1:2080';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_PHANTOM_MANUAL_LINK_TEST_DB',
    defaultNamePrefix: 'tentura_test_phantom_manual_link',
  );
  final skip = await pgSkipReason(target);

  group('Linking a private map entry to an existing account', () {
    late _Fixtures fixtures;
    late _LinkApi api;

    setUpAll(() async {
      final previousWarning =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      });
      final session = await setUpDisposablePgWriter(
        target: target,
        createPgmer2Extension: true,
      );
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });

      fixtures = _Fixtures(session.writer);
      final db = target.databaseEnv;
      await configureSessionDatabaseTestGraph(
        Env(
          environment: Environment.dev,
          serverUri: Uri.parse(_origin),
          publicOrigin: _origin,
          publicKey: Env.kJwtPublicKey,
          privateKey: Env.kJwtPrivateKey,
          pgHost: db.pgHost,
          pgPort: db.pgPort,
          pgDatabase: db.pgDatabase,
          pgUsername: db.pgUsername,
          pgPassword: db.pgPassword,
          maxConnectionCount: 8,
          workersCount: 1,
          printEnv: false,
          isDebugModeOn: false,
        ),
      );
      api = _LinkApi((await getIt.getAsync<RootRouter>()).routeHandler());
    });

    setUp(() => fixtures.reset());

    test(
      'a confirmed link records the manual merge and moves the pin under '
      'owner scope',
      () async {
        expect(await api.fieldPeerIds(), contains(_contact));
        expect(await fixtures.ownerScopeEnforcement(), 'on');
        await fixtures.seedPin();

        _expectLinked(await api.link(_contact));
        await api.confirmOnlyProposal();

        final person = (await fixtures.rows('phantom')).single;
        expect(person['merged_user_id'], _contact);
        expect(person['merge_origin'], 3);
        expect(person['merged_at'], isA<DateTime>());
        expect(await fixtures.rows('phantom_merge'), [
          allOf(
            containsPair('phantom_id', _person),
            containsPair('owner_id', _owner),
            containsPair('user_id', _contact),
            containsPair('origin', 3),
          ),
        ]);
        expect(await fixtures.rows('constellation_anchor'), [
          allOf(
            containsPair('viewer_id', _owner),
            containsPair('target_kind', 'PERSON'),
            containsPair('target_id', _contact),
            containsPair('x_units', 1.25),
            containsPair('y_units', 2.5),
          ),
        ]);
      },
    );

    test(
      'a link waits for the account and never changes trust or queues a '
      'merge',
      () async {
        final votes = await fixtures.rows(
          'vote_user',
          orderBy: 'subject, object',
        );
        expect(votes, [
          allOf(
            containsPair('subject', _owner),
            containsPair('object', _contact),
          ),
        ]);
        expect(await fixtures.rows('phantom_merge_job'), isEmpty);

        _expectLinked(await api.link(_contact));

        expect(
          (await fixtures.rows('phantom')).single['merged_user_id'],
          isNull,
          reason: 'Nothing merges before the account answers.',
        );
        expect(await fixtures.rows('phantom_merge'), isEmpty);
        expect(
          await fixtures.rows('vote_user', orderBy: 'subject, object'),
          votes,
        );

        await api.confirmOnlyProposal();

        expect(
          (await fixtures.rows('phantom')).single['merged_user_id'],
          _contact,
        );
        expect(
          await fixtures.rows('vote_user', orderBy: 'subject, object'),
          votes,
        );
        expect(await fixtures.rows('phantom_merge_job'), isEmpty);
      },
    );

    test(
      'a confirmed link removes the live invite and rejects acceptance of '
      'its code',
      () async {
        final code = await fixtures.seedInvite();
        expect(await api.previewStatus(code), 'available');

        _expectLinked(await api.link(_contact));
        await api.confirmOnlyProposal();

        expect(await fixtures.rows('invitation'), isEmpty);
        expect(await api.previewStatus(code), 'invalid');
        final reply = await api.acceptInvite(code);
        expect(reply['errors'], [
          containsPair('extensions', containsPair('code', '1002')),
        ], reason: jsonEncode(reply));
      },
    );

    test(
      'refuses an account outside the Field and preserves the invite and pin',
      () async {
        expect(
          await api.fieldPeerIds(),
          allOf(contains(_contact), isNot(contains(_other))),
        );
        await fixtures.seedInvite();
        await fixtures.seedPin();
        final before = await fixtures.snapshot();
        expect(before['phantom']!.single['merged_user_id'], isNull);
        expect(before['phantom_merge'], isEmpty);

        final reply = await api.link(_other);

        expect(await fixtures.snapshot(), before);
        _expectLinkRefused(reply);
      },
    );

    test(
      'reports that the invitee is joining and preserves the queued merge',
      () async {
        final code = await fixtures.seedInvite(claimedBy: _other);
        await fixtures.queueMerge(code);
        final before = await fixtures.snapshot();
        expect(before['invitation']!.single['invited_id'], _other);
        expect(before['phantom_merge_job']!.single['state'], 'queued');

        final reply = await api.link(_contact);

        expect(await fixtures.snapshot(), before);
        _expectLinkRefused(reply);
        final errors = reply['errors']! as List<Object?>;
        expect(
          errors.single,
          containsPair(
            'message',
            matches(
              RegExp('joining[ _-]*right[ _-]*now', caseSensitive: false),
            ),
          ),
        );
      },
    );

    test(
      'returns not-found to another account even when it can see the contact',
      () async {
        await fixtures.trustContact(_other);
        expect(await api.fieldPeerIds(actor: _other), contains(_contact));
        await fixtures.seedInvite();
        final before = await fixtures.snapshot();

        final reply = await api.link(_contact, actor: _other);

        expect(await fixtures.snapshot(), before);
        _expectLinkRefused(reply, code: '1002');
      },
    );

    test(
      'refuses to link an already merged entry and preserves its merge history',
      () async {
        await fixtures.seedPreviousMerge();
        final before = await fixtures.snapshot();
        expect(before['phantom']!.single['merged_user_id'], _other);
        expect(before['phantom_merge'], hasLength(1));

        final reply = await api.link(_contact);

        expect(await fixtures.snapshot(), before);
        _expectLinkRefused(reply);
      },
    );

    test('refuses to link a removed entry without creating a merge', () async {
      await fixtures.removePerson();
      final before = await fixtures.snapshot();
      expect(before['phantom'], isEmpty);
      expect(before['phantom_merge'], isEmpty);

      final reply = await api.link(_contact);

      expect(await fixtures.snapshot(), before);
      _expectLinkRefused(reply);
    });

    test(
      'refuses to link the entry to its owner and leaves it unmerged',
      () async {
        final before = await fixtures.snapshot();
        expect(before['phantom']!.single['merged_user_id'], isNull);

        final reply = await api.link(_owner);

        expect(await fixtures.snapshot(), before);
        _expectLinkRefused(reply);
      },
    );
    group('Manual link proposals', () {
      Future<PgNotificationRecorder> recordRealtime() async {
        final listener = await Connection.open(
          target.databaseEnv.pgEndpoint,
          settings: target.databaseEnv.pgEndpointSettings,
        );
        addTearDown(listener.close);
        await listener.execute('LISTEN entity_changes');
        final recorder = PgNotificationRecorder(
          listener.channels['entity_changes'],
        );
        addTearDown(recorder.cancel);
        await recorder.drain(sendBarrier: fixtures.notifyBarrier);
        return recorder;
      }

      Future<String> linkAndReadProposal() async {
        _expectLinked(await api.link(_contact));
        final ids = await api.pendingProposalIds(_contact);
        expect(ids, [isNotEmpty]);
        return ids.single;
      }

      test(
        'stores one pending proposal and merges nothing yet',
        () async {
          final votes = await fixtures.votes();
          expect(votes, isNotEmpty);
          _expectLinked(await api.link(_contact));

          expect(await fixtures.rows('phantom_merge'), isEmpty);
          expect(
            (await fixtures.rows('phantom')).single['merged_user_id'],
            isNull,
          );
          expect(await fixtures.votes(), votes);
          final proposals = await fixtures.proposals();
          expect(proposals, [
            allOf(
              containsPair('id', isNotEmpty),
              containsPair('owner_id', _owner),
              containsPair('phantom_id', _person),
              containsPair('user_id', _contact),
              containsPair('merge_id', isNull),
              containsPair('state', 'pending'),
            ),
          ]);
          expect(await api.pendingProposalIds(_contact), [
            proposals.single['id'],
          ]);
        },
      );

      test(
        'notifies the joiner of the proposal and records no merge activity',
        () async {
          await fixtures.trustContact(_other);
          final peersBefore = await api.fieldPeers(_other);
          expect(peersBefore, contains(containsPair('id', _contact)));
          final attentionBefore = await fixtures.attentionFor([
            _owner,
            _contact,
            _other,
          ]);
          final recorder = await recordRealtime();

          _expectLinked(await api.link(_contact));
          await recorder.flush(sendBarrier: fixtures.notifyBarrier);

          expect(
            recorder.messages,
            contains(
              allOf(
                containsPair('entity', 'phantom'),
                containsPair('user_ids', [_owner]),
              ),
            ),
          );
          final joinerHint = allOf(
            containsPair('entity', 'phantom'),
            containsPair('id', _contact),
            containsPair('event', 'update'),
            containsPair('user_ids', [_contact]),
          );
          expect(
            recorder.messages.where(
              (message) =>
                  message['entity'] == 'phantom' && message['id'] == _contact,
            ),
            [joinerHint],
          );
          expect(
            recorder.messages,
            everyElement(
              anyOf(joinerHint, containsPair('user_ids', everyElement(_owner))),
            ),
          );
          final attentionAfter = await fixtures.attentionFor([
            _owner,
            _contact,
            _other,
          ]);
          expect(
            attentionAfter,
            unorderedEquals(attentionBefore),
            reason: 'The owner hears about the merge only once it happens.',
          );
          expect(
            await api.fieldPeers(_other),
            unorderedEquals(peersBefore),
          );
          expect(await api.pendingProposalIds(_contact), [isNotEmpty]);
          expect(await api.pendingProposalIds(_owner), isEmpty);
          expect(await api.pendingProposalIds(_other), isEmpty);
        },
      );

      for (final (path, origin) in [
        ('Signing up with a map entry invitation', 1),
        ('Accepting a map entry invitation as an existing account', 2),
      ]) {
        test('$path merges without a link proposal', () async {
          final code = await fixtures.seedInvite();
          final String joiner;
          if (origin == 1) {
            final signup = await getIt<CredentialAuthCase>().resolveOrCreate(
              type: CredentialType.emailOtp,
              identifier: 'link-proposal-$code@example.test',
              displayName: 'New account',
              inviteId: code,
            );
            expect(signup.isNewAccount, isTrue);
            joiner = signup.accountId;
          } else {
            _expectSuccess(await api.acceptInvite(code), 'invitationAccept');
            joiner = _other;
          }
          await getIt<PhantomMergeCase>().runDue(
            leaseOwner: 'link-proposal-test-worker',
            clock: DateTime.timestamp,
          );

          await fixtures.expectCurrentMerge(joiner, origin: origin);
          expect(await api.pendingProposalIds(joiner), isEmpty);
          expect(await fixtures.proposals(), isEmpty);
        });
      }

      test(
        'confirming clears the pending proposal, merges the entry and keeps '
        'trust',
        () async {
          final votes = await fixtures.votes();
          final id = await linkAndReadProposal();
          expect(await fixtures.rows('phantom_merge'), isEmpty);

          _expectSuccess(
            await api.answerProposal(id, confirm: true),
            'phantomLinkProposalAnswer',
          );

          expect(await api.pendingProposalIds(_contact), isEmpty);
          await fixtures.expectProposalState(id, 'confirmed');
          final mergeId = await fixtures.expectCurrentMerge(
            _contact,
            origin: 3,
          );
          expect(
            (await fixtures.proposals()).single,
            containsPair('merge_id', mergeId),
          );
          expect(await fixtures.votes(), votes);
        },
      );

      test(
        'rejecting leaves the entry unlinked and preserves the owner’s '
        'private map data',
        () async {
          await fixtures.seedPin();
          await fixtures.seedNoteAndTag();
          await fixtures.trustContact(_other);
          final votes = await fixtures.votes();
          final peersBefore = await api.fieldPeers(_other);
          final attentionBefore = await fixtures.attentionFor([
            _contact,
            _other,
          ]);
          final recorder = await recordRealtime();
          _expectLinked(await api.link(_contact));
          expect(await fixtures.rows('phantom_merge'), isEmpty);
          final pin = await fixtures.rows('constellation_anchor');
          expect(pin, [
            allOf(
              containsPair('viewer_id', _owner),
              containsPair('target_kind', 'PHANTOM'),
              containsPair('target_id', _person),
            ),
          ]);
          final contact = await fixtures.contactName();
          expect(contact, isNull, reason: 'Only a merge names the account.');
          final personalData = await fixtures.noteAndTagRows();
          expect(personalData, {
            'notes': [containsPair('subject_phantom_id', _person)],
            'entry tags': [containsPair('phantom_id', _person)],
            'account tags': isEmpty,
          });
          final ids = await api.pendingProposalIds(_contact);
          expect(ids, [isNotEmpty]);
          final id = ids.single;
          await recorder.drain(sendBarrier: fixtures.notifyBarrier);

          _expectSuccess(
            await api.answerProposal(id, confirm: false),
            'phantomLinkProposalAnswer',
          );
          await recorder.flush(sendBarrier: fixtures.notifyBarrier);

          expect(await api.pendingProposalIds(_contact), isEmpty);
          expect(await api.pendingProposalIds(_other), isEmpty);
          expect(
            await fixtures.attentionFor([_contact, _other]),
            attentionBefore,
          );
          for (final message in recorder.messages) {
            expect(message, containsPair('user_ids', everyElement(_owner)));
          }
          expect(
            await api.fieldPeers(_other),
            unorderedEquals(peersBefore),
          );
          await fixtures.expectProposalState(id, 'rejected');
          expect(
            (await fixtures.rows('phantom')).single,
            allOf(
              containsPair('merged_user_id', isNull),
              containsPair('current_merge_id', isNull),
            ),
          );
          expect(await fixtures.rows('phantom_merge'), isEmpty);
          expect(await fixtures.rows('constellation_anchor'), pin);
          expect(await fixtures.contactName(), contact);
          expect(await fixtures.noteAndTagRows(), personalData);
          expect(await fixtures.votes(), votes);
        },
      );

      test(
        'only the addressed account can answer a pending proposal',
        () async {
          final id = await linkAndReadProposal();
          for (final actor in [_owner, _other]) {
            for (final confirm in [true, false]) {
              _expectProposalAnswerRefused(
                await api.answerProposal(id, confirm: confirm, actor: actor),
                code: '1002',
              );
              expect(await api.pendingProposalIds(_contact), [id]);
              await fixtures.expectProposalState(id, 'pending');
            }
          }
        },
      );

      test('answering an unknown proposal returns not-found', () async {
        _expectProposalAnswerRefused(
          await api.answerProposal('LP000000000000', confirm: true),
          code: '1002',
        );
      });

      for (final (confirm, state) in [
        (true, 'confirmed'),
        (false, 'rejected'),
      ]) {
        test('an already $state proposal refuses both answers', () async {
          final id = await linkAndReadProposal();
          _expectSuccess(
            await api.answerProposal(id, confirm: confirm),
            'phantomLinkProposalAnswer',
          );
          await fixtures.expectProposalState(id, state);

          for (final nextAnswer in [true, false]) {
            _expectProposalAnswerRefused(
              await api.answerProposal(id, confirm: nextAnswer),
            );
            await fixtures.expectProposalState(id, state);
          }
        });
      }

      test(
        'unlinking a pending link withdraws the proposal and prevents '
        'confirmation',
        () async {
          final id = await linkAndReadProposal();

          _expectSuccess(await api.unlink(), 'phantomUnmerge');

          final person = (await fixtures.rows('phantom')).single;
          expect(person['merged_user_id'], isNull);
          expect(person['current_merge_id'], isNull);
          expect(await api.pendingProposalIds(_contact), isEmpty);
          await fixtures.expectProposalState(id, 'withdrawn');
          _expectProposalAnswerRefused(
            await api.answerProposal(id, confirm: true),
          );
          expect(await api.pendingProposalIds(_contact), isEmpty);
          expect(await fixtures.rows('phantom_merge'), isEmpty);
        },
      );
    });
  }, skip: skip);
}

void _expectLinked(Map<String, Object?> reply) =>
    _expectSuccess(reply, 'phantomLink');

void _expectSuccess(Map<String, Object?> reply, String field) {
  expect(reply['errors'], isNull, reason: jsonEncode(reply));
  expect(reply['data'], {field: true});
}

void _expectProposalAnswerRefused(
  Map<String, Object?> reply, {
  String? code,
}) {
  expect(reply['errors'], [
    containsPair(
      'extensions',
      containsPair('code', code ?? allOf(isA<String>(), isNot('1000'))),
    ),
  ], reason: jsonEncode(reply));
  expect(
    (reply['data'] as Map<String, Object?>?)?['phantomLinkProposalAnswer'],
    isNull,
  );
}

void _expectLinkRefused(Map<String, Object?> reply, {String? code}) {
  // An undefined mutation or an internal error cannot stand in for a refusal.
  expect(reply['errors'], [
    containsPair(
      'extensions',
      containsPair('code', code ?? allOf(isA<String>(), isNot('1000'))),
    ),
  ], reason: jsonEncode(reply));
  expect((reply['data'] as Map<String, Object?>?)?['phantomLink'], isNull);
}

final class _LinkApi {
  const _LinkApi(this._handler);

  final Handler _handler;

  Future<Map<String, Object?>> link(String userId, {String actor = _owner}) =>
      _graphql(
        r'mutation Link($phantomId: String!, $userId: String!) {'
        r' phantomLink(phantomId: $phantomId, userId: $userId) }',
        {'phantomId': _person, 'userId': userId},
        actor: actor,
      );

  Future<Map<String, Object?>> acceptInvite(String code) => _graphql(
    r'mutation Accept($id: String!) { invitationAccept(id: $id) }',
    {'id': code},
    actor: _other,
  );

  Future<List<String>> pendingProposalIds(String actor) async {
    final reply = await _graphql(
      '{ phantomLinkProposals { id } }',
      const {},
      actor: actor,
    );
    expect(reply['errors'], isNull, reason: jsonEncode(reply));
    final data = reply['data']! as Map<String, Object?>;
    return [
      for (final row
          in (data['phantomLinkProposals']! as List<Object?>)
              .cast<Map<String, Object?>>())
        row['id']! as String,
    ];
  }

  Future<Map<String, Object?>> answerProposal(
    String id, {
    required bool confirm,
    String actor = _contact,
  }) => _graphql(
    r'mutation Answer($id: String!, $confirm: Boolean!) {'
    r' phantomLinkProposalAnswer(id: $id, confirm: $confirm) }',
    {'id': id, 'confirm': confirm},
    actor: actor,
  );

  /// The owner's «Unlink» without a merge ID.
  Future<Map<String, Object?>> unlink() => _graphql(
    r'mutation Unlink($phantomId: String!) {'
    r' phantomUnmerge(phantomId: $phantomId) }',
    {'phantomId': _person},
    actor: _owner,
  );

  Future<void> confirmOnlyProposal() => confirmPendingLink(
    (query, variables) => _graphql(query, variables, actor: _contact),
  );

  Future<Iterable<Object?>> fieldPeerIds({String actor = _owner}) async {
    return (await fieldPeers(actor)).map((peer) => peer['id']);
  }

  Future<List<Map<String, Object?>>> fieldPeers(String actor) async {
    final reply = await _graphql(
      '{ constellationField { peers {'
      ' id mergedPhantomId displayName hasPrivateAvatar privateAvatarObjectKey'
      ' } } }',
      const {},
      actor: actor,
    );
    expect(reply['errors'], isNull, reason: jsonEncode(reply));
    final data = reply['data']! as Map<String, Object?>;
    final field = data['constellationField']! as Map<String, Object?>;
    return (field['peers']! as List<Object?>).cast<Map<String, Object?>>();
  }

  Future<Object?> previewStatus(String code) async {
    final response = await _handler(
      Request('GET', Uri.parse('$_origin/api/v2/invite/$code/preview')),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return (jsonDecode(body) as Map<String, Object?>)['codeStatus'];
  }

  Future<Map<String, Object?>> _graphql(
    String query,
    Map<String, Object?> variables, {
    required String actor,
  }) async {
    final token = getIt<AuthCase>().issueAccessToken(actor).rawToken;
    final response = await _handler(
      Request(
        'POST',
        Uri.parse('$_origin/api/v2/graphql'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $token',
        },
        body: jsonEncode({'query': query, 'variables': variables}),
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return jsonDecode(body) as Map<String, Object?>;
  }
}

final class _Fixtures {
  const _Fixtures(this._writer);

  final Connection _writer;

  Future<void> reset() async {
    await _writer.execute('TRUNCATE TABLE public."user" CASCADE');
    for (final (index, id) in [_owner, _contact, _other].indexed) {
      await _writer.execute(
        Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
        parameters: {
          'id': id,
          'key': pgTestPublicKey('manual-link', index + 1),
        },
      );
    }
    await _scoped(
      '''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES (@person, @owner, @name)
''',
      {'person': _person, 'owner': _owner, 'name': _name},
    );
    await trustContact(_owner);
  }

  Future<void> trustContact(String viewer) async {
    await _writer.execute(
      Sql.named('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@viewer, @contact, 1)
'''),
      parameters: {'viewer': viewer, 'contact': _contact},
    );
  }

  Future<Object?> ownerScopeEnforcement() async =>
      (await _writer.execute('SHOW tentura.owner_scope_enforce')).single.single;

  Future<void> seedPin() async {
    await _scoped(
      '''
INSERT INTO public.constellation_anchor_cursor (viewer_id) VALUES (@owner)
''',
      {'owner': _owner},
    );
    await _scoped(
      '''
INSERT INTO public.constellation_anchor
  (id, viewer_id, phantom_id, x_units, y_units, coordinate_space_version, revision, placed_at)
VALUES ('CA000000000021', @owner, @person, 1.25, 2.5, 1, 0, 'epoch')
''',
      {'owner': _owner, 'person': _person},
    );
  }

  Future<String> seedInvite({String? claimedBy}) async {
    final result = await _scoped(
      '''
INSERT INTO public.invitation
  (user_id, phantom_id, addressee_name, invited_id, accepted_at, invite_origin)
VALUES (@owner, @person, @name, @claimant::text,
        CASE WHEN @claimant IS NOT NULL THEN now() END,
        CASE WHEN @claimant IS NOT NULL THEN 'existing_account' END)
RETURNING id
''',
      {
        'owner': _owner,
        'person': _person,
        'name': _name,
        'claimant': claimedBy,
      },
    );
    return result.single.single! as String;
  }

  Future<void> seedNoteAndTag() async {
    const tag = 'T1a117e000021';
    await _scoped(
      '''
INSERT INTO public.person_note (owner_id, subject_phantom_id, body)
VALUES (@owner, @person, 'Met at the library')
''',
      {'owner': _owner, 'person': _person},
    );
    await _scoped(
      '''
INSERT INTO public.person_tag (id, owner_id, name, glyph, color, ord)
VALUES (@tag, @owner, 'Library', 'L', 0, 0)
''',
      {'tag': tag, 'owner': _owner},
    );
    await _scoped(
      '''
INSERT INTO public.phantom_tag_member (tag_id, owner_id, phantom_id, source)
VALUES (@tag, @owner, @person, 0)
''',
      {'tag': tag, 'owner': _owner, 'person': _person},
    );
  }

  Future<Map<String, List<Map<String, Object?>>>> noteAndTagRows() async => {
    'notes': await rows('person_note', orderBy: 'owner_id, subject_phantom_id'),
    'entry tags': await rows(
      'phantom_tag_member',
      orderBy: 'tag_id, phantom_id',
    ),
    'account tags': await rows(
      'person_tag_member',
      orderBy: 'tag_id, person_id',
    ),
  };

  Future<void> queueMerge(String code) async {
    await _writer.execute(
      Sql.named('''
INSERT INTO public.phantom_merge_job
  (id, phantom_id, owner_id, user_id, origin, invitation_id, state)
VALUES ('PJ000000000021', @person, @owner, @user, 2, @code, 'queued')
'''),
      parameters: {
        'person': _person,
        'owner': _owner,
        'user': _other,
        'code': code,
      },
    );
  }

  Future<void> seedPreviousMerge() async {
    const merge = 'PM000000000021';
    await _scoped(
      '''
INSERT INTO public.phantom_merge (id, phantom_id, owner_id, user_id, origin, undo)
VALUES (@merge, @person, @owner, @user, 2, '{}'::jsonb)
''',
      {'merge': merge, 'person': _person, 'owner': _owner, 'user': _other},
    );
    await _scoped(
      '''
UPDATE public.phantom
SET merged_user_id = @user, merged_at = now(), merge_origin = 2, current_merge_id = @merge
WHERE id = @person
''',
      {'merge': merge, 'person': _person, 'user': _other},
    );
  }

  Future<void> removePerson() async {
    await _scoped('DELETE FROM public.phantom WHERE id = @person', {
      'person': _person,
    });
  }

  Future<Result> _scoped(String sql, Map<String, Object?> parameters) => _writer
      .executeWithOwnerScopes([_owner], Sql.named(sql), parameters: parameters);

  Future<String> expectCurrentMerge(String user, {required int origin}) async {
    final merges = await rows('phantom_merge');
    expect(merges, [
      allOf(
        containsPair('phantom_id', _person),
        containsPair('owner_id', _owner),
        containsPair('user_id', user),
        containsPair('origin', origin),
        containsPair('undone_at', isNull),
      ),
    ]);
    final mergeId = merges.single['id']! as String;
    expect(
      (await rows('phantom')).single,
      allOf(
        containsPair('merged_user_id', user),
        containsPair('current_merge_id', mergeId),
        containsPair('merge_origin', origin),
      ),
    );
    return mergeId;
  }

  Future<List<Map<String, Object?>>> proposals() async {
    final storage = await _writer.execute(
      "SELECT to_regclass('public.phantom_link_proposal') IS NOT NULL",
    );
    expect(
      storage.single.single,
      isTrue,
      reason: 'Link proposals must be stored in PostgreSQL.',
    );
    return rows('phantom_link_proposal');
  }

  Future<void> expectProposalState(String id, String state) async {
    expect(await proposals(), [
      allOf(containsPair('id', id), containsPair('state', state)),
    ]);
  }

  Future<List<Map<String, Object?>>> votes() =>
      rows('vote_user', orderBy: 'subject, object');

  /// The owner's name for the account; null when they never saved one.
  Future<Object?> contactName() async => (await _writer.execute(
    Sql.named('''
SELECT contact_name FROM public.user_contact
WHERE viewer_id = @owner AND subject_id = @user
'''),
    parameters: {'owner': _owner, 'user': _contact},
  )).singleOrNull?.single;

  Future<List<Map<String, Object?>>> attentionFor(List<String> users) async => [
    for (final row in await _writer.execute(
      Sql.named('''
SELECT occurrence.id, occurrence.event_type, recipient.account_id
FROM public.attention_occurrence occurrence
JOIN public.attention_occurrence_recipient recipient
  ON recipient.occurrence_id = occurrence.id
WHERE recipient.account_id = ANY(@users::text[])
ORDER BY occurrence.id, recipient.account_id
'''),
      parameters: {'users': users},
    ))
      row.toColumnMap(),
  ];

  Future<void> notifyBarrier(String token) async {
    await _writer.execute(
      Sql.named("SELECT pg_notify('entity_changes', @payload)"),
      parameters: {
        'payload': jsonEncode({'entity': 'barrier', 'id': token}),
      },
    );
  }

  Future<List<Map<String, Object?>>> rows(
    String table, {
    String orderBy = 'id',
  }) async => [
    for (final row in await _writer.execute(
      'SELECT * FROM public.$table ORDER BY $orderBy',
    ))
      row.toColumnMap(),
  ];

  Future<Map<String, List<Map<String, Object?>>>> snapshot() async => {
    for (final table in [
      'phantom',
      'invitation',
      'constellation_anchor',
      'phantom_merge',
      'phantom_merge_job',
    ])
      table: await rows(table),
    'vote_user': await rows('vote_user', orderBy: 'subject, object'),
  };
}
