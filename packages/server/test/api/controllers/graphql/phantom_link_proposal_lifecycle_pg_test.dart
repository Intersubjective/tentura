@Tags(['pg'])
library;

import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request;
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/pg_test_public_keys.dart';
import '../../../support/session_database_di_harness.dart';

// Owner B manually links a placeholder; Owner A invited the same person.
const _ownerB = 'U1fc7a0000001';
const _ownerA = 'U1fc7a0000002';
const _friend = 'U1fc7a0000003';
// Another account on Owner B's map; Fyodor's removal must not touch it.
const _bystander = 'U1fc7a0000004';
const _accountNames = {
  _ownerB: 'Boris Owner',
  _ownerA: 'Alice Owner',
  _friend: 'Fyodor Friend',
  _bystander: 'Bella Bystander',
};
const _privateNote = 'Met at the library';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_LINK_PROPOSAL_LIFECYCLE_TEST_DB',
    defaultNamePrefix: 'tentura_test_link_proposal_lifecycle',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);

  group('Linking a placeholder to an account over V2 GraphQL', () {
    late _Fixture fixture;
    late _Api api;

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
      await configureSessionDatabaseTestGraph(target.databaseEnv);
      api = _Api((await getIt.getAsync<RootRouter>()).routeHandler());
      fixture = _Fixture(session.writer, api);
    });

    setUp(() => fixture.reset());

    group('A manual link is a proposal the account must confirm', () {
      test(
        'keeps the entry a placeholder on the owner’s Field and changes no trust',
        () async {
          final entry = await fixture.createEntry(_ownerB);
          await fixture.trust(_ownerB, _friend);
          final votes = await fixture.votes();
          final projection = await fixture.projectedTrust(_ownerB, _friend);

          await api.link(entry, owner: _ownerB, recipient: _friend);

          expect(
            await api.pendingProposalIds(_friend),
            [isNotEmpty],
            reason: 'The account gets an «Is this you?» proposal.',
          );
          expect(
            await fixture.mergeState(_ownerB, entry),
            {'merged_user_id': null, 'current_merge_id': null},
            reason: 'Nothing merges before the account confirms.',
          );
          final field = await api.field(_ownerB);
          expect(
            field.phantomIds,
            contains(entry),
            reason: 'The owner still sees the placeholder on the Field.',
          );
          expect(field.mergedEntryIds, isNot(contains(entry)));
          expect(await fixture.votes(), votes);
          expect(
            await fixture.projectedTrust(_ownerB, _friend),
            projection,
          );
        },
      );

      test(
        'shows the owner which account the placeholder is waiting for',
        () async {
          final entry = await fixture.createEntry(_ownerB);
          final unrelated = await fixture.createEntry(_ownerB);
          await fixture.trust(_ownerB, _friend);

          await api.link(entry, owner: _ownerB, recipient: _friend);

          final phantoms = await api.fieldPendingLinks(_ownerB);
          expect(phantoms, {entry: _friend, unrelated: null});
          // The account may see other owners' placeholders (shared
          // visibility), but never this owner's pending link to itself.
          final friendView = await api.fieldPendingLinks(_friend);
          expect(
            friendView[entry],
            isNull,
            reason: 'Only the owner sees their pending link.',
          );
          expect(
            [
              for (final MapEntry(:key, :value) in friendView.entries)
                if (value == _friend) key,
            ],
            isEmpty,
            reason: 'The account sees no placeholder waiting for itself.',
          );
        },
      );

      test(
        '«That’s me» merges the placeholder onto the account for the owner',
        () async {
          final entry = await fixture.createEntry(_ownerB);
          await fixture.trust(_ownerB, _friend);
          final votes = await fixture.votes();
          await api.link(entry, owner: _ownerB, recipient: _friend);
          expect(
            (await api.field(_ownerB)).mergedEntryIds,
            isNot(contains(entry)),
            reason: 'Still pending before the answer.',
          );
          final id = (await api.pendingProposalIds(_friend)).single;

          await api.answer(id, confirm: true);

          expect(await fixture.mergeState(_ownerB, entry), {
            'merged_user_id': _friend,
            'current_merge_id': isA<String>(),
          });
          final field = await api.field(_ownerB);
          expect(
            field.peers,
            contains(equals({'id': _friend, 'mergedPhantomId': entry})),
          );
          expect(field.phantomIds, isNot(contains(entry)));
          expect(await api.pendingProposalIds(_friend), isEmpty);
          expect(await fixture.votes(), votes);
        },
      );
    });

    group('«Not me» reverts a manual link', () {
      test(
        'leaves the placeholder unlinked, not pending, with its private note',
        () async {
          final entry = await fixture.createEntry(_ownerB);
          await fixture.addNote(_ownerB, entry);
          await fixture.trust(_ownerB, _friend);
          final votes = await fixture.votes();
          await api.link(entry, owner: _ownerB, recipient: _friend);
          final id = (await api.pendingProposalIds(_friend)).single;

          await api.answer(id, confirm: false);

          expect(await fixture.mergeState(_ownerB, entry), {
            'merged_user_id': null,
            'current_merge_id': null,
          });
          final field = await api.field(_ownerB);
          expect(field.phantomIds, contains(entry));
          expect(field.mergedEntryIds, isNot(contains(entry)));
          expect(await api.fieldPendingLinks(_ownerB), {entry: null});
          expect(await fixture.notes(_ownerB, entry), [_privateNote]);
          expect(await api.pendingProposalIds(_friend), isEmpty);
          expect(await fixture.votes(), votes);
        },
      );
    });

    group('«Remove me from everyone’s maps» takes the account off owners’ '
        'maps', () {
      test(
        'without a pending proposal, an invitation merge returns to a marked '
        'placeholder and the owner’s trust is withdrawn',
        () async {
          final entry = await fixture.acceptInviteFrom(_ownerB);
          await fixture.addNote(_ownerB, entry);
          expect(
            await fixture.voteSubjects(_ownerB, _friend),
            unorderedEquals([_ownerB, _friend]),
            reason: 'Joining through the invitation creates mutual trust.',
          );
          expect(
            await fixture.trustTarget(_ownerB, _friend),
            greaterThan(0),
            reason: 'MeritRank sees the owner’s invitation trust.',
          );
          final friendTrust = await fixture.trustTarget(_friend, _ownerB);
          expect(await api.pendingProposalIds(_friend), isEmpty);
          expect(
            (await api.field(_ownerB)).peers,
            contains(equals({'id': _friend, 'mergedPhantomId': entry})),
          );

          await api.removeMe();

          expect(await fixture.mergeState(_ownerB, entry), {
            'merged_user_id': null,
            'current_merge_id': null,
          });
          final field = await api.field(_ownerB);
          expect(field.phantomIds, contains(entry));
          expect(field.mergedEntryIds, isNot(contains(entry)));
          expect(
            await api.fieldRemovalMarks(_ownerB),
            {entry: true},
            reason: 'The placeholder carries the removal mark.',
          );
          expect(
            (await api.peerRemovalMarks(_ownerB))[_friend],
            anyOf(isNull, isFalse),
            reason:
                'The mark moves to the placeholder; the account’s own node '
                'no longer shows «Someone asked to remove it».',
          );
          // Design D23 (issue-781-phantoms-architecture.md): unlinking an
          // invitation merge removes vote_user(owner -> account) and
          // re-projects the pair; the account's edge to the owner stays.
          expect(
            await fixture.voteSubjects(_ownerB, _friend),
            [_friend],
            reason: 'The owner’s trust goes; the account’s own vote stays.',
          );
          expect(
            await fixture.trustTarget(_ownerB, _friend),
            lessThanOrEqualTo(0),
            reason: 'MeritRank no longer receives the owner’s trust.',
          );
          expect(
            await fixture.trustTarget(_friend, _ownerB),
            friendTrust,
            reason: 'The account’s own trust edge is untouched.',
          );
          expect(await fixture.notes(_ownerB, entry), [_privateNote]);
        },
      );

      test(
        'with a pending proposal, every owner’s merged and proposed entries '
        'become marked placeholders',
        () async {
          final invited = await fixture.acceptInviteFrom(_ownerA);
          final seed = await fixture.acceptInviteFrom(_ownerB);
          final proposed = await fixture.createEntry(_ownerB);
          await api.link(proposed, owner: _ownerB, recipient: _friend);
          expect(await api.pendingProposalIds(_friend), [isNotEmpty]);
          for (final owner in [_ownerA, _ownerB]) {
            expect(await fixture.trustTarget(owner, _friend), greaterThan(0));
          }

          await api.removeMe();

          for (final (owner, entry) in [
            (_ownerA, invited),
            (_ownerB, seed),
            (_ownerB, proposed),
          ]) {
            expect(
              await fixture.mergeState(owner, entry),
              {'merged_user_id': null, 'current_merge_id': null},
              reason: '$entry on $owner’s map',
            );
            final field = await api.field(owner);
            expect(
              field.mergedEntryIds,
              isNot(contains(entry)),
              reason: '$entry on $owner’s Field',
            );
            expect(
              field.phantomIds,
              contains(entry),
              reason: '$entry is a placeholder again on $owner’s Field',
            );
          }
          expect(await api.fieldRemovalMarks(_ownerA), {invited: true});
          expect(await api.fieldRemovalMarks(_ownerB), {
            seed: true,
            proposed: true,
          });
          expect(await api.fieldPendingLinks(_ownerB), {
            seed: null,
            proposed: null,
          });
          expect(await api.pendingProposalIds(_friend), isEmpty);
          for (final owner in [_ownerA, _ownerB]) {
            expect(
              await fixture.voteSubjects(owner, _friend),
              [_friend],
              reason: '$owner’s invitation trust is withdrawn',
            );
            expect(
              await fixture.trustTarget(owner, _friend),
              lessThanOrEqualTo(0),
              reason: 'MeritRank no longer receives $owner’s trust.',
            );
          }
        },
      );

      test(
        'leaves other accounts’ merges and trust on the same owner’s map '
        'intact',
        () async {
          final friendEntry = await fixture.acceptInviteFrom(_ownerB);
          final bystanderEntry = await fixture.acceptInviteFrom(
            _ownerB,
            joiner: _bystander,
          );
          final bystanderVotes = await fixture.voteSubjects(
            _ownerB,
            _bystander,
          );
          final bystanderTrust = await fixture.projectedTrust(
            _ownerB,
            _bystander,
          );

          await api.removeMe();

          expect(
            await fixture.mergeState(_ownerB, friendEntry),
            {'merged_user_id': null, 'current_merge_id': null},
            reason: 'The removing account’s merge is undone.',
          );
          expect(
            await fixture.mergeState(_ownerB, bystanderEntry),
            {'merged_user_id': _bystander, 'current_merge_id': isA<String>()},
            reason: 'Another account’s merge on the same map stays.',
          );
          final field = await api.field(_ownerB);
          expect(
            field.peers,
            contains(
              equals({'id': _bystander, 'mergedPhantomId': bystanderEntry}),
            ),
          );
          expect(field.phantomIds, isNot(contains(bystanderEntry)));
          expect(await api.fieldRemovalMarks(_ownerB), {friendEntry: true});
          expect(
            await fixture.voteSubjects(_ownerB, _bystander),
            bystanderVotes,
          );
          expect(
            await fixture.projectedTrust(_ownerB, _bystander),
            bystanderTrust,
          );
        },
      );

      test(
        'asking twice leaves the same state as asking once',
        () async {
          final entry = await fixture.acceptInviteFrom(_ownerB);
          await api.removeMe();
          final merge = await fixture.mergeState(_ownerB, entry);
          final marks = await api.fieldRemovalMarks(_ownerB);
          final field = await api.field(_ownerB);
          final votes = await fixture.votes();
          final projection = await fixture.projectedTrust(_ownerB, _friend);
          expect(
            merge,
            {'merged_user_id': null, 'current_merge_id': null},
            reason: 'The first request already unlinks the merge.',
          );

          await api.removeMe();

          expect(await fixture.mergeState(_ownerB, entry), merge);
          expect(await api.fieldRemovalMarks(_ownerB), marks);
          final again = await api.field(_ownerB);
          expect(again.phantomIds, field.phantomIds);
          expect(again.peers, field.peers);
          expect(await fixture.votes(), votes);
          expect(await fixture.projectedTrust(_ownerB, _friend), projection);
        },
      );

      test(
        'for an account on nobody’s map, succeeds and changes nothing',
        () async {
          final entry = await fixture.createEntry(_ownerB);
          await fixture.trust(_ownerB, _friend);
          final votes = await fixture.votes();
          final projection = await fixture.projectedTrust(_ownerB, _friend);

          await api.removeMe();

          expect(
            await fixture.mergeState(_ownerB, entry),
            {'merged_user_id': null, 'current_merge_id': null},
          );
          expect(
            await api.fieldRemovalMarks(_ownerB),
            {entry: false},
            reason: 'A placeholder never linked to the account gets no mark.',
          );
          expect(await fixture.votes(), votes);
          expect(
            await fixture.projectedTrust(_ownerB, _friend),
            projection,
          );
        },
      );

      test(
        'unlinks a manual link the account had already confirmed',
        () async {
          final entry = await fixture.createEntry(_ownerB);
          await fixture.trust(_ownerB, _friend);
          final votes = await fixture.votes();
          final projection = await fixture.projectedTrust(_ownerB, _friend);
          await api.link(entry, owner: _ownerB, recipient: _friend);
          await api.answer(
            (await api.pendingProposalIds(_friend)).single,
            confirm: true,
          );
          expect(await fixture.mergeState(_ownerB, entry), {
            'merged_user_id': _friend,
            'current_merge_id': isA<String>(),
          });

          await api.removeMe();

          expect(await fixture.mergeState(_ownerB, entry), {
            'merged_user_id': null,
            'current_merge_id': null,
          });
          expect(await api.fieldRemovalMarks(_ownerB), {entry: true});
          final field = await api.field(_ownerB);
          expect(field.phantomIds, contains(entry));
          expect(field.mergedEntryIds, isNot(contains(entry)));
          expect(
            field.peers.map((peer) => peer['mergedPhantomId']),
            everyElement(isNull),
            reason: 'No node on the owner’s Field still looks merged.',
          );
          // Design D23 (issue-781-phantoms-architecture.md §5.3) withdraws
          // vote_user(owner -> account) only when undoing an invite-origin
          // merge. A manual link (D25) never creates trust (see the first
          // test), so the owner's own earlier trust stays as designed.
          expect(await fixture.votes(), votes);
          expect(
            await fixture.projectedTrust(_ownerB, _friend),
            projection,
          );
        },
      );
    });
  }, skip: skip);
}

typedef _Field = ({
  List<String> phantomIds,
  List<Map<String, Object?>> peers,
  List<Object?> mergedEntryIds,
});

final class _Api {
  const _Api(this._handler);

  final Handler _handler;

  Future<void> link(
    String entry, {
    required String owner,
    required String recipient,
  }) => _mutate(
    'phantomLink',
    r'mutation Link($phantomId: String!, $userId: String!) {'
        r' phantomLink(phantomId: $phantomId, userId: $userId) }',
    {'phantomId': entry, 'userId': recipient},
    actor: owner,
  );

  Future<void> answer(String id, {required bool confirm}) => _mutate(
    'phantomLinkProposalAnswer',
    r'mutation Answer($id: String!, $confirm: Boolean!) {'
        r' phantomLinkProposalAnswer(id: $id, confirm: $confirm) }',
    {'id': id, 'confirm': confirm},
    actor: _friend,
  );

  Future<void> removeMe() => _mutate(
    'phantomLinkProposalRemoveMe',
    'mutation RemoveMe { phantomLinkProposalRemoveMe }',
    const {},
    actor: _friend,
  );

  Future<List<String>> pendingProposalIds(String actor) async {
    final data = await _query('{ phantomLinkProposals { id } }', actor);
    return [
      for (final row in data['phantomLinkProposals']! as List<Object?>)
        (row! as Map<String, Object?>)['id']! as String,
    ];
  }

  Future<_Field> field(String actor) async {
    final data = await _query(
      '{ constellationField { phantoms { id } peers { id mergedPhantomId } } }',
      actor,
    );
    final field = data['constellationField']! as Map<String, Object?>;
    final peers = (field['peers']! as List<Object?>)
        .cast<Map<String, Object?>>();
    return (
      phantomIds: [
        for (final row in field['phantoms']! as List<Object?>)
          (row! as Map<String, Object?>)['id']! as String,
      ],
      peers: peers,
      mergedEntryIds: [
        for (final peer in peers)
          if (peer['mergedPhantomId'] != null) peer['mergedPhantomId'],
      ],
    );
  }

  /// The owner's placeholders with the account each one waits for.
  Future<Map<String, Object?>> fieldPendingLinks(String actor) async {
    final reply = await fieldPendingLinksReply(actor);
    expect(reply['errors'], isNull, reason: jsonEncode(reply));
    return _phantomColumn(reply, 'pendingLinkUserId');
  }

  Future<Map<String, Object?>> fieldPendingLinksReply(String actor) => _graphql(
    '{ constellationField { phantoms { id pendingLinkUserId } } }',
    const {},
    actor: actor,
  );

  Future<Map<String, Object?>> fieldRemovalMarks(String actor) async {
    final reply = await _graphql(
      '{ constellationField { phantoms { id removalRequested } } }',
      const {},
      actor: actor,
    );
    expect(reply['errors'], isNull, reason: jsonEncode(reply));
    return _phantomColumn(reply, 'removalRequested');
  }

  /// The «Someone asked to remove it» flag on the owner's real-person nodes.
  Future<Map<String, Object?>> peerRemovalMarks(String actor) async {
    final data = await _query(
      '{ constellationField { peers { id removalRequested } } }',
      actor,
    );
    final field = data['constellationField']! as Map<String, Object?>;
    return {
      for (final row
          in (field['peers']! as List<Object?>).cast<Map<String, Object?>>())
        row['id']! as String: row['removalRequested'],
    };
  }

  Map<String, Object?> _phantomColumn(
    Map<String, Object?> reply,
    String column,
  ) {
    final data = reply['data']! as Map<String, Object?>;
    final field = data['constellationField']! as Map<String, Object?>;
    return {
      for (final row
          in (field['phantoms']! as List<Object?>).cast<Map<String, Object?>>())
        row['id']! as String: row[column],
    };
  }

  Future<void> mutateInvitationAccept(String code, String actor) => _mutate(
    'invitationAccept',
    r'mutation Accept($id: String!) { invitationAccept(id: $id) }',
    {'id': code},
    actor: actor,
  );

  Future<Map<String, Object?>> _query(String query, String actor) async {
    final reply = await _graphql(query, const {}, actor: actor);
    expect(reply['errors'], isNull, reason: jsonEncode(reply));
    return reply['data']! as Map<String, Object?>;
  }

  Future<void> _mutate(
    String field,
    String query,
    Map<String, Object?> variables, {
    required String actor,
  }) async {
    final reply = await _graphql(query, variables, actor: actor);
    expect(reply['errors'], isNull, reason: jsonEncode(reply));
    expect(reply['data'], {field: true});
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
        Uri.parse('http://127.0.0.1:2080/api/v2/graphql'),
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

final class _Fixture {
  _Fixture(this._writer, this._api);

  final Connection _writer;
  final _Api _api;
  int _entryNumber = 0;

  Future<void> reset() async {
    await _writer.execute('TRUNCATE TABLE public."user" CASCADE');
    for (final (index, account) in _accountNames.entries.indexed) {
      await _writer.execute(
        Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @name, @key)
'''),
        parameters: {
          'id': account.key,
          'name': account.value,
          'key': pgTestPublicKey('link-lifecycle', index + 1),
        },
      );
    }
    _entryNumber = 0;
  }

  Future<String> createEntry(String owner) async {
    final number = ++_entryNumber;
    final entry = 'PH${number.toRadixString(16).padLeft(12, '0')}';
    await _ownerSql(
      owner,
      '''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES (@entry, @owner, @name)
''',
      {'entry': entry, 'name': 'Placeholder $number'},
    );
    return entry;
  }

  /// [joiner] (the friend by default) joins through the owner's placeholder
  /// invitation.
  Future<String> acceptInviteFrom(
    String owner, {
    String joiner = _friend,
  }) async {
    final entry = await createEntry(owner);
    final invite = await _ownerSql(
      owner,
      '''
INSERT INTO public.invitation (user_id, phantom_id, addressee_name)
VALUES (@owner, @entry, 'Seed for joiner') RETURNING id
''',
      {'entry': entry},
    );
    await _api.mutateInvitationAccept(
      invite.single.single! as String,
      joiner,
    );
    await getIt<PhantomMergeCase>().runDue(
      leaseOwner: 'link-lifecycle-test-worker',
      clock: DateTime.timestamp,
    );
    expect(await mergeState(owner, entry), {
      'merged_user_id': joiner,
      'current_merge_id': isA<String>(),
    }, reason: 'Invitation merge for $entry');
    return entry;
  }

  Future<void> trust(String subject, String object) => _writer.execute(
    Sql.named('''
INSERT INTO public.vote_user (subject, object, amount) VALUES (@subject, @object, 1)
ON CONFLICT DO NOTHING
'''),
    parameters: {'subject': subject, 'object': object},
  );

  Future<void> addNote(String owner, String entry) => _ownerSql(
    owner,
    '''
INSERT INTO public.person_note (owner_id, subject_phantom_id, body)
VALUES (@owner, @entry, @body)
''',
    {'entry': entry, 'body': _privateNote},
  );

  Future<List<Object?>> notes(String owner, String entry) async => [
    for (final row in await _ownerSql(
      owner,
      '''
SELECT body FROM public.person_note
WHERE owner_id = @owner AND subject_phantom_id = @entry
''',
      {'entry': entry},
    ))
      row.single,
  ];

  Future<Map<String, Object?>> mergeState(String owner, String entry) async =>
      (await _ownerSql(
        owner,
        '''
SELECT merged_user_id, current_merge_id FROM public.phantom
WHERE owner_id = @owner AND id = @entry
''',
        {'entry': entry},
      )).single.toColumnMap();

  Future<List<Map<String, Object?>>> votes() async => [
    for (final row in await _writer.execute(
      'SELECT subject, object, amount FROM public.vote_user '
      'ORDER BY subject, object',
    ))
      row.toColumnMap(),
  ];

  Future<List<Object?>> voteSubjects(String owner, String user) async => [
    for (final row in await _writer.execute(
      Sql.named('''
SELECT subject FROM public.vote_user
WHERE (subject = @owner AND object = @user)
   OR (subject = @user AND object = @owner)
ORDER BY subject
'''),
      parameters: {'owner': owner, 'user': user},
    ))
      row.single,
  ];

  Future<List<List<Object?>>> projectedTrust(String owner, String user) async =>
      [
        for (final row in await _writer.execute(
          Sql.named('''
SELECT subject, object, trust_w, wall_d, target_w, prev_sent_weight
FROM public.user_trust_edge
WHERE (subject = @owner AND object = @user)
   OR (subject = @user AND object = @owner)
ORDER BY subject
'''),
          parameters: {'owner': owner, 'user': user},
        ))
          row.toList(),
      ];

  /// The weight MeritRank is told [subject] gives [object]; 0 without an edge.
  Future<double> trustTarget(String subject, String object) async {
    final rows = await _writer.execute(
      Sql.named('''
SELECT target_w FROM public.user_trust_edge
WHERE subject = @subject AND object = @object
'''),
      parameters: {'subject': subject, 'object': object},
    );
    return rows.isEmpty ? 0 : (rows.single.single! as num).toDouble();
  }

  Future<Result> _ownerSql(
    String owner,
    String sql,
    Map<String, Object?> parameters,
  ) => _writer.executeWithOwnerScopes(
    [owner],
    Sql.named(sql),
    parameters: {'owner': owner, ...parameters},
  );
}
