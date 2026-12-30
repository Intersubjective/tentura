@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

import 'mcp_capability_outward_pg_test.dart' show seedDirectInvite;
import 'mcp_phantom_lifecycle_fixture.dart';
import 'mcp_transport_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => McpPgFixture.register('lifecycle_access', (fixture) {
  test(
    'read-only discovery retains lifecycle reads and omits owner-side people writes',
    () async {
      final owner = await actor(fixture(), 'Owner');
      final full = listedMcpToolNames(
        await listMcpTools(fixture().probe, owner.token),
      );
      expect(full, containsAll([...lifecycleReads, ...ownerWrites]));
      await fixture().oauth.query('DELETE FROM public.oauth_authorize_tx');
      final readOnly = await owner.people.token(owner.id);
      final names = listedMcpToolNames(
        await listMcpTools(fixture().probe, readOnly),
      );
      expect(names, containsAll(lifecycleReads));
      expect(names.where(ownerWrites.contains), isEmpty);
      expectMcpScopeDenial(
        await callPeopleReadTool(fixture(), readOnly, invitationCreate, {
          'operation_id': 'no-grant',
          'addressee_name': 'Helper',
        }),
        'people.write',
      );
      expect(await owner.rows('invitation'), isEmpty);
    },
  );

  for (final tool in [
    promptSkip,
    promptAnswer,
    acknowledge,
    answerProposal,
    removeMe,
  ]) {
    test('$tool cannot act on another account’s prompt or proposal', () async {
      final owner = await actor(fixture(), 'Owner');
      final recipient = await actor(fixture(), 'Recipient');
      final outsider = await actor(fixture(), 'Outsider', allScopes: true);
      final prompt = tool == promptSkip || tool == promptAnswer;
      late final String foreign;
      if (prompt) {
        await seedDirectInvite(fixture(), owner.id, recipient.id);
        foreign = recipient.id;
        expect(
          await owner.graph(
            'inviteSeedPromptState',
            'inviteSeedPromptState(subjectId: "$foreign") { state }',
          ),
          {'state': 'pending'},
        );
      } else {
        await owner.people.voteFor(owner.id, recipient.id);
        await owner.sees(recipient.id);
        final person = await owner.people.createPhantom(owner.id, 'Helper');
        foreign = await owner.proposeThroughApp(person, recipient);
      }
      // A missing tool also returns invalid params. Prove discovery first.
      expect(
        listedMcpToolNames(await listMcpTools(fixture().probe, outsider.token)),
        prompt ? isNot(contains(tool)) : contains(tool),
      );
      final before = await owner.snapshot([
        ...claimTables,
        'joiner_review_acknowledgement',
        'invite_seed_prompt_state',
        'person_capability_event',
        'phantom_removal_request',
      ]);
      Future<Object?> reject(String id, String op) async {
        final args = switch (tool) {
          promptAnswer => {
            'subject_id': id,
            'slugs': ['pets'],
          },
          promptSkip => {'subject_id': id},
          answerProposal => {'id': id, 'answer': 'confirm'},
          acknowledge => await outsider.reviewInput(id),
          _ => <String, Object?>{},
        };
        // Remove-me has no target in GraphQL. A self-only action can reject
        // an injected selector at schema validation, before authorization.
        if (args.isEmpty) {
          final reply = await outsider.call(tool, {
            'operation_id': op,
            'confirm': true,
            'proposal_id': id,
          });
          expect(await owner.snapshot(before.keys), before);
          final body = jsonDecode(reply.body) as JsonObject;
          if (body.containsKey('error')) {
            expectMcpError(reply, -32602);
            return body['error'];
          }
          final error = refusal(reply);
          expect(error['code'], isIn(['not_found', 'phantom_unavailable']));
          return error;
        }
        if (prompt) {
          final reply = await outsider.call(tool, {
            'operation_id': op,
            ...args,
            if (tool == promptAnswer) 'confirm': true,
          });
          expect(await owner.snapshot(before.keys), before);
          return expectUnknownTool(reply);
        }
        final error = await outsider.denied(tool, op, args);
        expect(
          error['code'],
          isIn(['not_found', 'phantom_unavailable', 'conflict']),
        );
        expect(await owner.snapshot(before.keys), before);
        return error;
      }

      expect(
        await reject(foreign, 'foreign'),
        await reject(generateId(prompt ? 'U' : 'LP'), 'missing'),
      );
    });
  }

  for (final visible in [false, true]) {
    test(
      visible
          ? 'seeing an owner grants no control over their entry, invitation, ties or another viewer’s hide'
          : 'foreign invitations, private people and ties have the same denial as missing IDs and no effects',
      () async {
        final owner = await actor(fixture(), 'Owner');
        final outsider = await actor(fixture(), 'Outsider');
        final target = await outsider.people.createUser('Target');
        await outsider.people.voteFor(outsider.id, target);
        await outsider.sees(target);
        final person = await owner.people.createPhantom(
          owner.id,
          'Private helper',
        );
        final code = (await owner.appInvite())['id']! as String;
        await owner.personalCode(person);
        final tie =
            (await owner.apply(tiesSet, 'seed-tie', {
                  'from_id': owner.id,
                  'to_id': person,
                  'kind': 'know_each_other',
                }))['tie_id']!
                as String;
        if (visible) {
          final neighbour = await actor(fixture(), 'Neighbour');
          await neighbour.sees(owner.id);
          await neighbour.storeHide(person);
          await outsider.sees(owner.id);
        }
        await outsider.expectNotShared(
          person,
          visibleOwner: visible ? owner.id : null,
        );
        final missing = generateId('PH');
        final before = await owner.snapshot([
          ...claimTables,
          'phantom_tie',
          'phantom_link_hint_dismissal',
          'phantom_viewer_hide',
          'phantom_removal_request',
          'phantom_removal_request_quota',
          'person_note',
          'phantom_contact_point',
          'phantom_capability_label',
        ]);
        var attempt = 0;
        Future<void> compare(
          String tool,
          String key,
          String foreign,
          String absent,
          List<String> reasons, [
          JsonObject extra = const {},
        ]) async {
          Future<JsonObject> reject(String id) async {
            final error = await outsider.denied(tool, 'denied-${attempt++}', {
              key: id,
              ...extra,
            });
            expect(error['code'], isIn(reasons), reason: tool);
            expect(await owner.snapshot(before.keys), before, reason: tool);
            return error;
          }

          expect(await reject(foreign), await reject(absent), reason: tool);
        }

        const unavailable = ['phantom_unavailable', 'not_found'];
        await compare(
          updatePerson,
          'person_id',
          person,
          missing,
          [...unavailable, 'person_unavailable'],
          {'name': 'Changed'},
        );
        await compare(removePerson, 'person_id', person, missing, unavailable);
        await compare(tiesSet, 'tie_id', tie, generateId('PTI'), [
          'tie_unavailable',
        ]);
        for (final (foreign, own) in [
          ('from_id', 'to_id'),
          ('to_id', 'from_id'),
        ]) {
          await compare(
            tiesSet,
            foreign,
            person,
            missing,
            ['tie_unavailable'],
            {own: outsider.id, 'kind': 'know_each_other'},
          );
        }
        for (final tool in [invitationUpdate, invitationDelete]) {
          await compare(
            tool,
            'id',
            code,
            generateId('I'),
            ['not_found', 'invitation_unavailable'],
            {
              if (tool == invitationUpdate) 'addressee_name': 'Changed',
            },
          );
        }
        for (final tool in [
          inviteRotate,
          link,
          unmerge,
          hintDismiss,
          unhide,
          ...foreignEntryActions,
        ]) {
          await compare(tool, 'phantom_id', person, missing, unavailable, {
            if (tool == link || tool == hintDismiss) 'user_id': target,
          });
        }
        for (final id in [person, missing]) {
          final result = await outsider.apply(
            invitesPrepare,
            'private-${attempt++}',
            {
              'person_ids': [id],
            },
          );
          expect(
            jsonRows(result['results']).single,
            containsPair('reason', 'not_found'),
          );
          expect(await owner.snapshot(before.keys), before);
        }
      },
    );
  }

  test(
    'a blocked viewer gets the same refusal for an entry as for a missing id',
    () async {
      final owner = await actor(fixture(), 'Map owner');
      final viewer = await actor(fixture(), 'Viewer');
      final source = await owner.people.createPhantom(
        owner.id,
        'Shared helper',
      );
      await viewer.sees(owner.id);
      await viewer.expectNotShared(source, visibleOwner: owner.id);
      await owner.people.ownerWrite(
        owner.id,
        'INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) VALUES (@owner, @viewer, @owner)',
        {'owner': owner.id, 'viewer': viewer.id},
      );
      // Keep the owner in the peer set so it is the block that denies access.
      await viewer.sees(owner.id);
      await viewer.expectNotShared(source);
      final before = await viewer.snapshot([
        ...claimTables,
        'phantom_viewer_hide',
        'phantom_removal_request',
        'phantom_removal_request_quota',
        'phantom_tie',
      ]);
      var attempt = 0;
      for (final tool in [
        hide,
        unhide,
        addToMap,
        inviteFromShared,
        requestRemoval,
      ]) {
        Future<JsonObject> reject(String id) async {
          final error = await viewer.denied(tool, 'blocked-${attempt++}', {
            'phantom_id': id,
          });
          expect(
            error['code'],
            isIn(['phantom_unavailable', 'not_found']),
            reason: tool,
          );
          expect(await viewer.snapshot(before.keys), before, reason: tool);
          return error;
        }

        expect(
          await reject(source),
          await reject(generateId('PH')),
          reason: tool,
        );
      }
    },
  );
}, lastInclusiveVersion: '0436');
