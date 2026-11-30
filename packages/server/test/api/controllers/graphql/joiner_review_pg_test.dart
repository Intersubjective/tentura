@Tags(['pg'])
library;

import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request;
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/pg_test_public_keys.dart';
import '../../../support/session_database_di_harness.dart';

const _alice = 'U781b40000001';
const _boris = 'U781b40000002';
const _chloe = 'U781b40000003';
const _diana = 'U781b40000004';
const _joiner = 'U781b40000005';
const _other = 'U781b40000006';

const _accountNames = {
  _alice: 'Alice Petrov',
  _boris: 'Boris Khan',
  _chloe: 'Chloe Martin',
  _diana: 'Diana Rivera',
  _joiner: 'Uma Bell',
  _other: 'Victor Cole',
};

const _reviewQuery = '''
query MyJoinerReview {
  joinerReview {
    count
    owners { id title }
    pendingProposals { id ownerTitle }
  }
}
''';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_JOINER_REVIEW_TEST_DB',
    defaultNamePrefix: 'tentura_test_joiner_review',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);

  group('Joiner review over V2 GraphQL', () {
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

    test(
      'shows account names for both signup and later invitation merges',
      () async {
        final recipient = await fixture.signUpWithInviteFrom(_alice);
        await fixture.acceptInviteFrom(_boris, recipient: recipient);

        _expectReview(
          await api.review(actor: recipient),
          owners: [_alice, _boris],
        );
      },
    );

    test('counts an owner once after two separate invitation merges', () async {
      final first = await fixture.acceptInviteFrom(_alice);
      final second = await fixture.acceptInviteFrom(_alice);
      expect(first, isNot(second));

      _expectReview(await api.review(), owners: [_alice]);
    });

    test('drops just the owner whose invitation merge was undone', () async {
      final entry = await fixture.acceptInviteFrom(_alice);
      await fixture.acceptInviteFrom(_boris);

      final before = await api.review();
      await fixture.undo(owner: _alice, entry: entry);
      final after = await api.review();

      _expectReview(before, owners: [_alice, _boris]);
      _expectReview(after, owners: [_boris]);
    });

    test(
      'shows the proposing account name and an answerable proposal ID',
      () async {
        final proposal = await fixture.proposeLink(_alice);
        final review = await api.review();
        _expectReview(review, proposals: {proposal.id: _alice});

        final payload = review['data']! as Map<String, Object?>;
        final result = payload['joinerReview']! as Map<String, Object?>;
        final entries = result['pendingProposals']! as List<Object?>;
        final entry = entries.single! as Map<String, Object?>;
        await api.answer(entry['id']! as String, confirm: true);
        expect(await fixture.proposalStates(), {proposal.id: 'confirmed'});
      },
    );

    test('lists only proposals awaiting an answer', () async {
      final confirmed = await fixture.proposeLink(_alice);
      final rejected = await fixture.proposeLink(_boris);
      final withdrawn = await fixture.proposeLink(_chloe);
      final pending = await fixture.proposeLink(_diana);
      await api.answer(confirmed.id, confirm: true);
      await api.answer(rejected.id, confirm: false);
      await fixture.undo(owner: _chloe, entry: withdrawn.entry);

      expect(await fixture.proposalStates(), {
        confirmed.id: 'confirmed',
        rejected.id: 'rejected',
        withdrawn.id: 'withdrawn',
        pending.id: 'pending',
      });
      _expectReview(
        await api.review(),
        owners: [_alice],
        proposals: {pending.id: _diana},
      );
    });

    test('counts a manual link only after the recipient confirms it', () async {
      await fixture.acceptInviteFrom(_boris);
      final proposal = await fixture.proposeLink(_alice);

      final before = await api.review();
      await api.answer(proposal.id, confirm: true);
      final after = await api.review();

      _expectReview(before, owners: [_boris], proposals: {proposal.id: _alice});
      _expectReview(after, owners: [_alice, _boris]);
    });

    test(
      'reading twice leaves all proposals pending and the owners unchanged',
      () async {
        await fixture.acceptInviteFrom(_boris);
        final first = await fixture.proposeLink(_alice);
        final second = await fixture.proposeLink(_chloe);
        final pending = {first.id: 'pending', second.id: 'pending'};
        expect(await fixture.proposalStates(), pending);

        final firstRead = await api.review();
        expect(await fixture.proposalStates(), pending);
        final secondRead = await api.review();
        expect(await fixture.proposalStates(), pending);

        final proposals = {first.id: _alice, second.id: _chloe};
        _expectReview(firstRead, owners: [_boris], proposals: proposals);
        _expectReview(secondRead, owners: [_boris], proposals: proposals);
      },
    );

    test('another signed-in account receives only its own review', () async {
      await fixture.acceptInviteFrom(_alice);
      await fixture.acceptInviteFrom(_boris);
      final proposal = await fixture.proposeLink(_alice);
      await fixture.acceptInviteFrom(_chloe, recipient: _other);

      final joiner = await api.review();
      final other = await api.review(actor: _other);

      _expectReview(other, owners: [_chloe]);
      _expectReview(
        joiner,
        owners: [_alice, _boris],
        proposals: {proposal.id: _alice},
      );
    });

    test('requires sign-in before returning review data', () async {
      await fixture.acceptInviteFrom(_alice);
      await fixture.proposeLink(_boris);

      final reply = await api.review(actor: null);

      expect(reply['errors'], [
        containsPair('extensions', containsPair('code', '1102')),
      ], reason: jsonEncode(reply));
      expect((reply['data'] as Map<String, Object?>?)?['joinerReview'], isNull);
    });

    test('returns zero and empty lists for an account with no links', () async {
      _expectReview(await api.review());
    });

    test(
      'the schema limits the caller’s review to public owner and proposal fields',
      () async {
        final queryType = await api.schemaType('Query');
        final review = _schemaFields(queryType)['joinerReview'];
        expect(review, isNotNull, reason: 'V2 Query must expose joinerReview');
        expect(
          review!['args'],
          isEmpty,
          reason: 'The JWT selects the recipient',
        );

        final reviewFields = _schemaFields(
          await api.schemaType(
            _namedType(review['type']! as Map<String, Object?>),
          ),
        );
        expect(
          reviewFields.keys,
          unorderedEquals(['count', 'owners', 'pendingProposals']),
        );

        final ownerType = reviewFields['owners']!['type']!;
        final ownerFields = _schemaFields(
          await api.schemaType(
            _namedType(ownerType as Map<String, Object?>),
          ),
        );
        expect(ownerFields.keys, unorderedEquals(['id', 'title']));

        final proposalType = reviewFields['pendingProposals']!['type']!;
        final proposalFields = _schemaFields(
          await api.schemaType(
            _namedType(proposalType as Map<String, Object?>),
          ),
        );
        expect(proposalFields.keys, unorderedEquals(['id', 'ownerTitle']));
      },
    );
  }, skip: skip);
}

void _expectReview(
  Map<String, Object?> reply, {
  List<String> owners = const [],
  Map<String, String> proposals = const {},
}) {
  expect(reply['errors'], isNull, reason: jsonEncode(reply));
  expect(reply['data'], {
    'joinerReview': {
      'count': owners.length,
      'owners': unorderedEquals([
        for (final owner in owners)
          {'id': owner, 'title': _accountNames[owner]},
      ]),
      'pendingProposals': unorderedEquals([
        for (final proposal in proposals.entries)
          {'id': proposal.key, 'ownerTitle': _accountNames[proposal.value]},
      ]),
    },
  });
}

Map<String, Map<String, Object?>> _schemaFields(Map<String, Object?> type) => {
  for (final field
      in (type['fields']! as List<Object?>).cast<Map<String, Object?>>())
    field['name']! as String: field,
};

String _namedType(Map<String, Object?> type) =>
    type['name'] as String? ??
    _namedType(type['ofType']! as Map<String, Object?>);

final class _Api {
  const _Api(this._handler);

  final Handler _handler;

  Future<Map<String, Object?>> review({String? actor = _joiner}) =>
      _graphql(_reviewQuery, const {}, actor: actor);

  Future<void> answer(String id, {required bool confirm}) => mutate(
    'phantomLinkProposalAnswer',
    r'mutation Answer($id: String!, $confirm: Boolean!) {'
        r' phantomLinkProposalAnswer(id: $id, confirm: $confirm) }',
    {'id': id, 'confirm': confirm},
    actor: _joiner,
  );

  Future<void> mutate(
    String field,
    String query,
    Map<String, Object?> variables, {
    required String actor,
  }) async {
    final reply = await _graphql(query, variables, actor: actor);
    expect(reply['errors'], isNull, reason: jsonEncode(reply));
    expect(reply['data'], {field: true});
  }

  Future<Map<String, Object?>> schemaType(String name) async {
    final reply = await _graphql(
      r'''
query ReviewSchemaType($name: String!) {
  __type(name: $name) {
    fields(includeDeprecated: true) {
      name
      args { name }
      type { name ofType { name ofType { name ofType { name } } } }
    }
  }
}
''',
      {'name': name},
      actor: _joiner,
    );
    expect(reply['errors'], isNull, reason: jsonEncode(reply));
    final data = reply['data']! as Map<String, Object?>;
    expect(data['__type'], isA<Map<String, Object?>>(), reason: name);
    return data['__type']! as Map<String, Object?>;
  }

  Future<Map<String, Object?>> _graphql(
    String query,
    Map<String, Object?> variables, {
    required String? actor,
  }) async {
    final response = await _handler(
      Request(
        'POST',
        Uri.parse('http://127.0.0.1:2080/api/v2/graphql'),
        headers: {
          'content-type': 'application/json',
          if (actor != null)
            'authorization':
                'Bearer ${getIt<AuthCase>().issueAccessToken(actor).rawToken}',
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
          'key': pgTestPublicKey('joiner-review', index + 1),
        },
      );
    }
    _entryNumber = 0;
  }

  Future<String> acceptInviteFrom(
    String owner, {
    String recipient = _joiner,
  }) async {
    final invite = await _createInvite(owner);
    await _api.mutate(
      'invitationAccept',
      r'mutation Accept($id: String!) { invitationAccept(id: $id) }',
      {'id': invite.code},
      actor: recipient,
    );
    await _finishInviteMerge(
      owner,
      invite.entry,
      recipient: recipient,
      origin: 2,
    );
    return invite.entry;
  }

  Future<String> signUpWithInviteFrom(String owner) async {
    final invite = await _createInvite(owner);
    final signup = await getIt<CredentialAuthCase>().resolveOrCreate(
      type: CredentialType.emailOtp,
      identifier: 'joiner-review@example.test',
      displayName: 'New account',
      inviteId: invite.code,
    );
    expect(signup.isNewAccount, isTrue);
    await _finishInviteMerge(
      owner,
      invite.entry,
      recipient: signup.accountId,
      origin: 1,
    );
    return signup.accountId;
  }

  Future<({String code, String entry})> _createInvite(String owner) async {
    final entry = await _createEntry(owner);
    final invite = await _ownerSql(
      owner,
      '''
INSERT INTO public.invitation (user_id, phantom_id, addressee_name)
VALUES (@owner, @entry, 'Private invitation addressee') RETURNING id
''',
      {'entry': entry},
    );
    return (code: invite.single.single! as String, entry: entry);
  }

  Future<void> _finishInviteMerge(
    String owner,
    String entry, {
    required String recipient,
    required int origin,
  }) async {
    await getIt<PhantomMergeCase>().runDue(
      leaseOwner: 'joiner-review-test-worker',
      clock: DateTime.timestamp,
    );
    final current = await _ownerSql(
      owner,
      '''
SELECT merged_user_id, merge_origin, current_merge_id FROM public.phantom
WHERE id = @entry AND owner_id = @owner
''',
      {'entry': entry},
    );
    expect(current, [
      [recipient, origin, isA<String>()],
    ], reason: 'Invitation merge for $entry');
  }

  Future<({String id, String entry})> proposeLink(String owner) async {
    final entry = await _createEntry(owner);
    await _writer.execute(
      Sql.named('''
INSERT INTO public.vote_user (subject, object, amount) VALUES (@owner, @user, 1)
ON CONFLICT DO NOTHING
'''),
      parameters: {'owner': owner, 'user': _joiner},
    );
    await _api.mutate(
      'phantomLink',
      r'mutation Link($phantomId: String!, $userId: String!) {'
          r' phantomLink(phantomId: $phantomId, userId: $userId) }',
      {'phantomId': entry, 'userId': _joiner},
      actor: owner,
    );
    final proposals = await _ownerSql(
      owner,
      '''
SELECT p.id, p.state FROM public.phantom_link_proposal p
JOIN public.phantom_merge m ON m.id = p.merge_id
WHERE m.phantom_id = @entry AND p.owner_id = @owner AND p.user_id = @user
''',
      {'entry': entry, 'user': _joiner},
    );
    expect(proposals, [
      [matches(r'^LP[0-9a-f]{12}$'), 'pending'],
    ]);
    return (id: proposals.single.first! as String, entry: entry);
  }

  Future<void> undo({required String owner, required String entry}) async {
    final current = await _ownerSql(
      owner,
      '''
SELECT current_merge_id FROM public.phantom WHERE id = @entry AND owner_id = @owner
''',
      {'entry': entry},
    );
    expect(current.single.single, isA<String>());
    await _api.mutate(
      'phantomUnmerge',
      r'mutation Undo($phantomId: String!, $mergeId: String!) {'
          r' phantomUnmerge(phantomId: $phantomId, mergeId: $mergeId) }',
      {'phantomId': entry, 'mergeId': current.single.single},
      actor: owner,
    );
  }

  Future<Map<String, String>> proposalStates() async {
    final result = await _writer.execute(
      Sql.named(
        'SELECT id, state FROM public.phantom_link_proposal WHERE user_id = @user',
      ),
      parameters: {'user': _joiner},
    );
    return {for (final row in result) row[0]! as String: row[1]! as String};
  }

  Future<String> _createEntry(String owner) async {
    final number = ++_entryNumber;
    final entry = 'PH${number.toRadixString(16).padLeft(12, '0')}';
    await _ownerSql(
      owner,
      '''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES (@entry, @owner, @name)
''',
      {'entry': entry, 'name': 'Private map nickname $number'},
    );
    return entry;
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
