@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'mcp_cooperation_fixture.dart';
import 'mcp_cooperation_writes_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const absentTargetRefusals = {
  preview: 'person_unavailable',
  promote: 'person_unavailable',
  pin: 'post_unavailable',
  unpin: 'post_unavailable',
};

Future<void> main() => controlTests('control_privacy', (fixture) {
  test(
    'published settings examples match discovery and reach their documented outcome',
    () async {
      final c = fixture();
      final frozen = requireJsonMap(
        jsonDecode(File(legacySchemaSnapshot).readAsStringSync()),
      );
      final schemas = requireJsonMap(frozen['tools']);
      final tools = listedMcpTools(
        await listMcpTools(c.data.mcp.probe, c.viewer.token),
      );
      for (final name in [
        ...personalReads,
        ...writeScopes.keys,
        blockPerson,
        'tentura_post_get',
      ]) {
        final matches = tools.where((tool) => tool['name'] == name);
        expect(matches, hasLength(1), reason: name);
        final published = requireJsonMap(schemas[name]);
        for (final field in ['inputSchema', 'outputSchema']) {
          expect(
            matches.single[field],
            published[field],
            reason: '$name $field',
          );
        }
        if (name == blockPerson || name == 'tentura_post_get') continue;
        final calls = jsonRows(published['legacyCalls']);
        expect(calls, isNotEmpty, reason: name);
        for (final args in calls) {
          // The examples' people and Posts do not exist in this database, so
          // a tool acting on one refuses it by name. The same example aimed at
          // a live target must succeed: a tool that only refuses fails here.
          final refusal = absentTargetRefusals[name];
          final before = await controlState(c);
          var live = args;
          if (refusal != null) {
            expectMcpRefusal(await c.viewer.call(name, args), refusal);
            expect(await controlState(c), before, reason: name);
            live = {
              ...args,
              ...name == preview
                  ? {'person_id': await c.person('Neighbour')}
                  : (await editFor(c, name)).args,
              if (args.containsKey('operation_id'))
                'operation_id': generateId('O'),
            };
          }
          if (personalReads.contains(name)) {
            final output = await c.read(name, live);
            switch (name) {
              case settings:
                expect(output['notifications'], await c.preferences());
              case blocks || inherited:
                expect(output['items'], isEmpty, reason: name);
              case preview:
                expect(output, {
                  'cascadeCandidateCount': 0,
                  'cascadeCapped': false,
                  'openCommitmentCount': 0,
                  'willWithdrawEdge': false,
                });
            }
          } else {
            expectApplied(await c.viewer.call(name, live));
            final logged = await c.data.privacy.operations(c.grant, name);
            expect(
              logged
                  .where((row) => row[0] == live['operation_id'])
                  .map((row) => row[1]),
              ['done'],
              reason: name,
            );
          }
        }
      }
    },
  );

  test(
    'even full discovery excludes account security and negative trust',
    () async {
      final c = fixture();
      final tools = listedMcpTools(
        await listMcpTools(c.data.mcp.probe, c.viewer.token),
      );
      final names = tools.map((t) => t['name']);
      expect(
        names,
        containsAll([
          ...personalReads,
          ...writeScopes.keys,
          'tentura_connect',
          'tentura_disconnect',
        ]),
      );
      final security = RegExp(
        r'_(credentials?|password|sign_?in|sign_?out|login|logout|sessions?|oauth|grants?|seed|mnemonic|recovery|delete_account|account_delete|profile_delete|fcm|push_token|private_key)(_|$)',
      );
      for (final tool in tools) {
        final name = tool['name']! as String;
        // Invitation questions and routing attestations are not account seeds.
        if (!{
          'tentura_invite_seed_prompt_answer',
          'tentura_invite_seed_prompt_skip',
          'tentura_seed_routing_attestation',
        }.contains(name)) {
          expect(name, isNot(matches(security)));
        }
        final schema = requireJsonMap(tool['inputSchema']);
        expect(
          jsonEncode(schema),
          isNot(matches(RegExp(r'"(trust_amount|vote_amount|amount)"\s*:'))),
          reason: name,
        );
        if (personalReads.contains(name)) {
          expect(tool['annotations'], containsPair('readOnlyHint', true));
          if (name == settings) expect(schema['properties'] ?? {}, isEmpty);
        }
      }
      final inventory = readInventory();
      for (final row in inventoryRows(inventory)) {
        if (row['exclusion'] == 'credentials' ||
            row['exclusion'] == 'sessions' ||
            row['exclusion'] == 'grant management' ||
            row['exclusion'] == 'account deletion') {
          expect(row['status'], 'excluded', reason: '${row['id']}');
          expect(row['exclusionReason'], isNotEmpty);
          expect(row['tools'], isEmpty);
        }
      }
      for (final entry in {
        'gql.SignIn': 'credentials',
        'gql.SignUp': 'credentials',
        'gql.SignOut': 'sessions',
        'gql.FcmRegisterToken': 'sessions',
        'gql.FcmTokenDelete': 'sessions',
        'gql.ProfileDelete': 'account deletion',
        'screen.CredentialsScreen': 'credentials',
        'screen.RecoverScreen': 'credentials',
        'route.post.api-v2-session-access-token': 'sessions',
        for (final id in [
          'MyAgentGrants',
          'AgentGrantUpdate',
          'AgentGrantRevoke',
          'AgentOperations',
          'AgentOperationUndo',
        ])
          'gql.$id': 'grant management',
        for (final method in ['get', 'post'])
          'route.$method.email-unsubscribe': 'credentials',
      }.entries) {
        final row = rowById(inventory, entry.key);
        expect(row['exclusion'], entry.value);
        expect(row['exclusionReason'], isNot(entry.value));
      }
    },
  );

  test(
    'settings never disclose credential, grant, session or device data',
    () async {
      final c = fixture();
      await c.data.mcp.oauth.query(
        '''
INSERT INTO public.account_credential (id,account_id,type,identifier)
VALUES ('Cprivate',@user,'email_otp','private@example.test')
''',
        {'user': c.owner},
      );
      final result = await c.read(settings);
      expect(
        result.keys,
        unorderedEquals([
          'displayName',
          'bio',
          'handle',
          'availability',
          'discoverability',
          'noisyWallEnabled',
          'notifications',
        ]),
      );
      expect(result['notifications'], await c.preferences());
      expect(result['availability'], {'isLimited': false, 'resumeOn': null});
      final text = jsonEncode(result);
      for (final secret in [
        'private@example.test',
        c.viewer.token,
        c.viewer.grant,
        c.viewer.jwt,
      ]) {
        expect(text.contains(secret), isFalse);
      }
      expect(
        text,
        isNot(
          matches(
            RegExp(
              'credential|password|session|token|grant|private_?key|seed|@',
              caseSensitive: false,
            ),
          ),
        ),
      );
    },
  );

  test('personal reads require tentura.read and stop after revocation', () async {
    final c = fixture();
    final family = await c.cascade();
    final reader = await c.asUser(c.owner, 'tentura.read');
    final writer = await c.asUser(c.owner, 'profile.write');
    final calls = <String, JsonObject>{
      settings: {},
      blocks: {},
      inherited: {'origin_id': family.origin},
      preview: {'person_id': await c.person('Neighbour')},
    };
    final before = await c.blockState();
    for (final call in calls.entries) {
      expectMcpScopeDenial(
        await writer.call(call.key, call.value),
        'tentura.read',
      );
      expect(await reader.read(call.key, call.value), isNotEmpty);
    }
    await c.data.mcp.oauth.query(
      'UPDATE public.agent_grant SET revoked_at=clock_timestamp() WHERE id=@grant::uuid',
      {'grant': reader.grant},
    );
    for (final call in calls.entries) {
      expectMcpUnauthenticated(await reader.call(call.key, call.value));
    }
    expect(await c.blockState(), before);
  });

  for (final tool in writeScopes.keys) {
    test(
      '$tool refuses credentials, deletion and owner substitution atomically',
      () async {
        final c = fixture();
        final edit = await editFor(c, tool);
        final other = await c.person('Other owner');
        final before = await controlState(c);
        for (final field in {
          'email': 'other@example.test',
          'password': 'not-a-password',
          'delete_account': true,
          'user_id': other,
        }.entries) {
          expectInvalid(
            await c.write(tool, {...edit.args, field.key: field.value}),
          );
          expect(await controlState(c), before, reason: field.key);
        }
        expectApplied(await c.write(tool, edit.args));
        final applied = await controlState(c);
        expect(applied, isNot(equals(before)));
        expect(applied['votes'], before['votes']);
      },
    );
  }

  test(
    'connect adds and disconnect removes one person’s trust mark, and neither takes a negative amount',
    () async {
      final c = fixture();
      final id = await c.person('Neighbour');
      await c.trust.makeVisible([id]);
      final args = {'person_id': id};
      expect(await c.trust.vote(id), isNull);
      for (final tool in ['tentura_connect', 'tentura_disconnect']) {
        expectInvalid(await c.write(tool, {...args, 'amount': -1}));
      }
      expect(await c.trust.vote(id), isNull);
      expectApplied(await c.write('tentura_connect', args));
      expect(await c.trust.vote(id), 1);
      // Existing contract: disconnect is a destructive tool, so this grant's
      // negative-only mode asks first for it and not for connect.
      final disconnect = {...args, 'confirm_trust_loss': true};
      const op = 'remove-mark';
      expectConfirmationRequired(
        await c.write('tentura_disconnect', disconnect, operation: op),
      );
      expect(await c.trust.vote(id), 1);
      expectApplied(
        await c.write(
          'tentura_disconnect',
          disconnect,
          operation: op,
          confirm: true,
        ),
      );
      expect(await c.trust.vote(id), 0);
    },
  );

  test(
    'previewing a block and editing the profile leave an existing trust mark alone',
    () async {
      final c = fixture();
      final id = await c.person('Neighbour');
      await c.people.voteFor(c.owner, id);
      // The app warns about a withdrawn edge only once the mark was projected.
      await c.data.mcp.oauth.query(
        '''
INSERT INTO public.user_trust_edge (subject, object, prev_sent_weight)
VALUES (@owner, @id, 1)
ON CONFLICT (subject, object) DO UPDATE SET prev_sent_weight = 1
''',
        {'owner': c.owner, 'id': id},
      );
      final votes = await c.viewer.rows('vote_user');
      expect(votes, isNotEmpty);
      expect(
        await c.read(preview, {'person_id': id}),
        containsPair('willWithdrawEdge', true),
      );
      expect(await c.viewer.rows('vote_user'), votes);
      expectApplied(await c.write(profile, {'bio': 'Garden helper'}));
      expect((await c.personal())['bio'], 'Garden helper');
      expect(await c.viewer.rows('vote_user'), votes);
    },
  );
});
