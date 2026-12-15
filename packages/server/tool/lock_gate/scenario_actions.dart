import 'package:postgres/postgres.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/entity/person_auto_tag_kind.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/people_tag_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart';
import 'package:tentura_server/data/repository/agent_operation_repository.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/invite_acceptance.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/entity/person_tag.dart';
import 'package:tentura_server/domain/entity/phantom_pending_forward.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura_server/domain/port/constellation_new_people_repository_port.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_pending_forward_repository_port.dart';
import 'package:tentura_server/domain/port/private_avatar_repository_port.dart';
import 'package:tentura_server/domain/port/trust_ledger_port.dart';
import 'package:tentura_server/domain/trust/ledger_evidence.dart';
import 'package:tentura_server/domain/trust/trust_evidence_kind.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/constellation_anchor_case.dart';
import 'package:tentura_server/domain/use_case/constellation_layout_snapshot_case.dart';
import 'package:tentura_server/domain/use_case/constellation_tag_magnet_case.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/field_arrange_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/people_tags_case.dart';
import 'package:tentura_server/domain/use_case/person_note_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_forward_delivery_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/domain/use_case/phantom_tie_case.dart';
import 'package:tentura_server/domain/use_case/user_block_case.dart';
import 'package:tentura_server/domain/use_case/user_erasure_case.dart';
import 'package:tentura_server/domain/use_case/user_trust_edge_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../test/support/ledger_pair_checkpoint.dart';
import 'path_table.dart';
import 'scenario_registry.dart';

typedef ScenarioAction = Future<void> Function();

/// Resolves fixture keys once, before either caller starts. Setup commits on
/// the disposable database, separately from the transactions under test.
Future<(ScenarioAction, ScenarioAction, String)> prepareActions(
  Connection db,
  Scenario scenario,
) async {
  final paths = {scenario.first.path, scenario.second.path};
  final inviteLedger = isInviteLedger(scenario);
  final users = {
    for (final row in await db.execute(
      'SELECT display_name, id FROM public."user" ORDER BY id',
    ))
      row[0]! as String: row[1]! as String,
  };
  final workingMerge = paths.contains('merge job');
  final preapprovedDelivery = isPreapprovedDeliveryOffer(scenario);
  final ownerName = workingMerge || preapprovedDelivery ? 'Avery' : 'Blair';
  final owner = users[ownerName]!;
  final peer = users['Casey']!;
  final delivery = paths.contains('delivery');
  final unmerge = paths.contains('unmerge');
  // The fixture author already forwarded to Blair. Vote on that inbound
  // contact while Blair delivers to the linked recipient Casey.
  final needsNewVote =
      scenario.first.checkpoint == votesAfterSubjectCounter &&
      (delivery || unmerge);
  final votePeer = isDeliveryEngagementVote(scenario) || needsNewVote
      ? users['Avery']!
      : peer;
  final batchPeers = isLedgerBatchVsSingle(scenario)
      ? [
          for (final MapEntry(key: name, value: id) in users.entries)
            if (name == 'Avery' || name == 'Casey') id,
        ]
      : null;
  // These actions reject a contact with a queued join before opening their
  // transaction. Keep them on the same owner scope as the worker's job.
  final firstChecksJoining = switch (scenario.first.path) {
    'Copy link' ||
    'New link' ||
    'phantom delete' ||
    'pending-forward recording' ||
    'manual link' => true,
    _ => false,
  };
  Future<String> contact(int number) => _id(
    db,
    '''
SELECT id FROM public.phantom
WHERE owner_id = @owner AND display_name = @name
''',
    {'owner': owner, 'name': '$ownerName contact $number'},
  );
  // Contact 1 carries a pending Request, so its acceptance defers reciprocal
  // votes until merge. Race the immediate trust write on a clean contact,
  // keeping competing link actions on that same invitation.
  final immediateInvite =
      paths.contains('invite accept') && !inviteLedger && !delivery && !unmerge;
  final phantom = await contact(
    immediateInvite || (workingMerge && firstChecksJoining) ? 2 : 1,
  );
  var request = await _id(
    db,
    "SELECT id FROM public.beacon WHERE title = 'Shared Request'",
  );
  if (workingMerge &&
      scenario.first.checkpoint == deliveryEngagementAfterPair) {
    // The usual Request is Avery's own. Give Avery an unresolved incoming
    // edge so this delivery projects engagement while racing Avery's job.
    final author = users['Blair']!;
    request = (await getIt<BeaconCase>().create(
      userId: author,
      title: 'Request forwarded to the merge owner',
      description: 'An incoming Request for the delivery collision.',
    )).id;
    await db.execute(
      Sql.named('''
INSERT INTO public.beacon_forward_edge (id, beacon_id, sender_id, recipient_id)
VALUES (@edge, @request, @author, @recipient)
'''),
      parameters: {
        'edge': generateId('F'),
        'request': request,
        'author': author,
        'recipient': owner,
      },
    );
  }
  final phantoms = getIt<PhantomCase>();
  final merges = getIt<PhantomMergeCase>();
  final subject = PersonSubject.phantom(phantom);
  final ownerErasure = isOwnerErasureManualLink(scenario);
  if (ownerErasure) {
    await getIt<UserTrustEdgeCase>().setUserVote(
      subjectUserId: owner,
      objectUserId: peer,
      amount: 1,
    );
  }

  late final String invitation;
  if (isSignupEngagementVote(scenario)) {
    invitation = (await getIt<InvitationCase>().create(
      userId: owner,
      addresseeName: 'Fixture joiner',
      beaconId: request,
    )).id;
  } else if (immediateInvite) {
    invitation = await phantoms.saveInvite(
      ownerId: owner,
      id: phantom,
      rotate: false,
    );
  } else if ((delivery || unmerge) &&
      (scenario.first.path == 'invite accept' ||
          scenario.first.path == 'signup')) {
    // Linking the other caller's contact can retire its invitation. Use an
    // active invite on a different contact under the same owner.
    invitation = await phantoms.saveInvite(
      ownerId: owner,
      id: await contact(3),
      rotate: false,
    );
  } else if (paths.contains('invite accept') || paths.contains('signup')) {
    final invites = await db.execute(
      Sql.named(
        inviteLedger
            ? '''
SELECT id FROM public.invitation WHERE user_id = @owner AND invited_id IS NULL
  AND phantom_id IS NULL AND beacon_id IS NULL
ORDER BY id LIMIT 1
'''
            : '''
SELECT id FROM public.invitation WHERE user_id = @owner AND invited_id IS NULL
ORDER BY (phantom_id = @phantom) IS TRUE DESC, id LIMIT 1
''',
      ),
      parameters: {'owner': owner, if (!inviteLedger) 'phantom': phantom},
    );
    invitation = invites.single.single! as String;
  }

  late final String tag;
  final arranging = paths.contains('field arrange apply');
  if (arranging || paths.contains('tag ops') || paths.contains('tag magnet')) {
    tag = (await getIt<PeopleTagsCase>().create(
      ownerId: owner,
      name: 'Neighbours',
      clientOpId: 'fixture-tag',
    )).id;
  }
  late final String grantId;
  if (arranging) {
    await getIt<PeopleTagsCase>().applyMembers(
      ownerId: owner,
      clientOpId: 'layout-member',
      ops: [
        {
          'tagId': tag,
          'personId': await contact(4),
          'op': 'add',
          'source': kPersonTagSourceManual,
        },
      ],
    );
    await db.execute('''
INSERT INTO public.agent_client (id, kind, verified)
VALUES ('https://agent.example.test/layout', 'cimd', true)
ON CONFLICT (id) DO NOTHING
''');
    grantId = await _id(
      db,
      '''
INSERT INTO public.agent_grant
  (user_id, client_id, resource, scopes, policy, label, terms_version)
SELECT @owner, 'https://agent.example.test/layout', uri, ARRAY['field.write'],
       '{"confirm_mode":"all_outward","admission_mode":"known_only","daily_outward_budget":37}'::jsonb,
       'Layout writer', '2026-12'
FROM public.oauth_resource WHERE uri LIKE '%/mcp'
RETURNING id::text
''',
      {'owner': owner},
    );
  }
  final tagSnapshots = <String, PersonTagSnapshot>{};
  for (final (side, op) in [
    (scenario.first, 'first'),
    (scenario.second, 'second'),
  ]) {
    if (side.checkpoint != LockStepHook.tagRestoreBeforeMemberFk) continue;
    final tags = getIt<PeopleTagsCase>();
    final restored = await tags.create(
      ownerId: owner,
      name: 'Restore $op',
      clientOpId: 'fixture-tag-$op',
    );
    await tags.applyMembers(
      ownerId: owner,
      clientOpId: 'fixture-member-$op',
      ops: [
        {
          'tagId': restored.id,
          'personId': peer,
          'op': 'add',
          'source': kPersonTagSourceManual,
        },
      ],
    );
    tagSnapshots[op] = await tags.delete(
      ownerId: owner,
      id: restored.id,
      clientOpId: 'fixture-delete-$op',
    );
  }
  late final String snapshot;
  if (paths.contains('layout snapshot restore')) {
    snapshot = (await getIt<ConstellationLayoutSnapshotCase>().save(
      viewerId: owner,
      kind: 0,
      reason: 0,
      clientOpId: 'fixture-snapshot',
    )).id;
  }
  late final String draft;
  if (paths.contains('draft deletion')) {
    draft = (await getIt<BeaconCase>().create(
      userId: owner,
      title: 'Private draft',
      draft: true,
    )).id;
  }
  late final String tie;
  if (paths.contains('tie deletion by author')) {
    tie = await getIt<PhantomTieCase>().create(
      author: owner,
      from: PersonSubject.user(owner),
      to: subject,
      kind: PhantomTieKind.knowEachOther,
    );
  }
  late final String offer;
  final claimedDelivery =
      preapprovedDelivery || isRecipientErasureDelivery(scenario);
  late final PhantomForwardClaim deliveryClaim;
  final inviteUnmerge = [scenario.first, scenario.second].any(
    (side) => side.checkpoint == LockStepHook.unmergeAfterVoteDelete,
  );
  // The competing merge job and a manual delivery offer need separate
  // phantom lifecycles when unmerge starts from an invite.
  final unmergeTarget = unmerge && (workingMerge || (inviteUnmerge && delivery))
      ? await contact(2)
      : phantom;
  if (isInviteUnmergeLedger(scenario)) {
    final code = await phantoms.saveInvite(
      ownerId: owner,
      id: unmergeTarget,
      rotate: false,
    );
    final accepted = await getIt<InvitationCase>().acceptAsExisting(
      code: code,
      userId: peer,
    );
    if (accepted != InviteAcceptance.accepted) {
      throw StateError('The fixture phantom invite was not accepted');
    }
    await merges.runDue(
      leaseOwner: 'fixture-invite',
      clock: DateTime.timestamp,
    );
  } else if (inviteUnmerge) {
    // Seed the invite-origin branch without claiming unrelated fixture jobs.
    await getIt<UserTrustEdgeCase>().setUserVote(
      subjectUserId: owner,
      objectUserId: peer,
      amount: 1,
    );
    await merges.merge(
      ownerId: owner,
      phantomId: unmergeTarget,
      userId: peer,
      origin: PhantomMergeOrigin.inviteExisting.code,
    );
  }
  if (delivery || (unmerge && !inviteUnmerge)) {
    // The queued job and a previously linked forward have distinct phantom
    // lifecycles, but still act on the same owner and contact pair.
    // Avery's first contact already has a queued merge. Use a fresh contact
    // for the author's share to Casey, who can offer via the existing edge.
    final authorShare = delivery && (workingMerge || preapprovedDelivery);
    final linkTarget = authorShare
        ? await contact(2)
        : delivery
        ? phantom
        : unmergeTarget;
    if (authorShare) {
      await phantoms.forwardRequest(
        ownerId: owner,
        phantomId: linkTarget,
        beaconId: request,
        note: 'Fixture forward',
        preapprove: preapprovedDelivery,
      );
    }
    await getIt<UserTrustEdgeCase>().setUserVote(
      subjectUserId: owner,
      objectUserId: peer,
      amount: 1,
    );
    await getIt<UserTrustEdgeCase>().setUserVote(
      subjectUserId: peer,
      objectUserId: owner,
      amount: 1,
    );
    if (claimedDelivery) {
      // Stop setup at the committed invite claim, before post-merge delivery.
      deliveryClaim = await getIt<OwnerGraphTransactionPort>().run(
        {owner},
        owner,
        (scope) async {
          final repository = getIt<PhantomMergeRepositoryPort>();
          final target = (ownerId: owner, phantomId: linkTarget, userId: peer);
          final entry = await repository.lockEntry(scope, target);
          if (entry == null || !entry.active) {
            throw StateError(
              'Expected an active phantom for the delivery claim',
            );
          }
          final mergeId = await repository.merge(
            scope,
            target,
            origin: PhantomMergeOrigin.inviteExisting,
            displayName: entry.displayName,
          );
          final claims = await getIt<PhantomPendingForwardRepositoryPort>()
              .assignForMerge(
                scope,
                phantomId: linkTarget,
                senderId: owner,
                mergeId: mergeId,
                recipientId: peer,
                source: PhantomForwardDeliverySource.inviteClaim,
              );
          return claims.single;
        },
      );
    } else {
      await merges.link(ownerId: owner, phantomId: linkTarget, userId: peer);
      if (delivery) {
        offer = await _id(
          db,
          '''
SELECT id FROM public.phantom_pending_forward
WHERE phantom_id = @phantom AND state = 'offered'
''',
          {'phantom': linkTarget},
        );
      }
    }
  }
  if (paths.contains('closure review')) {
    await db.execute(
      Sql.named('''
INSERT INTO public.beacon_closure
  (beacon_id, epoch, status, opened_at, closes_at, finalized_at)
VALUES (@request, 1, 1, now() - interval '1 day', now(), now())
'''),
      parameters: {'request': request},
    );
    await db.execute(
      Sql.named('''
INSERT INTO public.beacon_closure_member (beacon_id, epoch, user_id, active_at_open)
VALUES (@request, 1, @owner, true), (@request, 1, @peer, true)
'''),
      parameters: {'request': request, 'owner': owner, 'peer': peer},
    );
  }
  final checkpoints = {scenario.first.checkpoint, scenario.second.checkpoint};
  final erasesPinnedPerson =
      paths.containsAll({'anchor batch', 'account erasure'}) ||
      checkpoints.contains(LockStepHook.erasureAnchorBeforeCursor);
  final peerRequest = isMixedAnchorErasure(scenario)
      ? (await getIt<BeaconCase>().create(
          userId: peer,
          title: 'Request pinned during erasure',
          description: 'A published Request owned by the pinned person.',
        )).id
      : null;
  final personTarget = ConstellationAnchorPersonTarget(peer);
  final anchorTarget = switch (peerRequest) {
    final request? => ConstellationAnchorBeaconTarget(request),
    null
        when erasesPinnedPerson ||
            checkpoints.contains(LockStepHook.tagRestoreBeforeMemberFk) =>
      personTarget,
    null => ConstellationAnchorPhantomTarget(phantom),
  };
  if (erasesPinnedPerson) {
    await getIt<ConstellationAnchorCase>().apply(
      viewerId: owner,
      ops: [
        AnchorApplyOp(
          clientOpId: 'fixture-person-anchor',
          kind: AnchorOpKind.upsert,
          target: personTarget,
          position: const ConstellationAnchorPosition(
            xUnits: 1,
            yUnits: 2,
            coordinateSpaceVersion: 1,
          ),
        ),
      ],
    );
  }
  // The token covers all live pins, including the erasure fixture above.
  late final String previewToken;
  if (arranging) {
    previewToken = (await getIt<FieldArrangeCase>().preview(
      viewerId: owner,
      groups: [(tagId: tag, personIds: null)],
    )).previewToken;
  }
  final invitePair = [owner, peer]..sort();
  var inviteLedgerWrite = 0;
  final author = users['Avery']!;
  late final String approvalEdge;
  if (paths.contains('pre-approval set')) {
    // Forwarding requires mutual visibility, not just an inbound edge.
    for (final (from, to) in [(author, peer), (peer, author)]) {
      await getIt<UserTrustEdgeCase>().setUserVote(
        subjectUserId: from,
        objectUserId: to,
        amount: 1,
      );
    }
  }
  if (paths.contains('pre-approval revoke')) {
    approvalEdge = await _id(
      db,
      '''
UPDATE public.beacon_forward_edge SET preapproved_at = now()
WHERE beacon_id = @request AND sender_id = @author AND recipient_id = @peer
RETURNING id
''',
      {'request': request, 'author': author, 'peer': peer},
    );
  }

  ScenarioAction bind(ScenarioSide side, String op) => switch (side.path) {
    'offer help' => () => getIt<HelpOfferCase>().offerHelp(
      beaconId: request,
      userId: peer,
    ),
    'pre-approval set' => () async {
      await getIt<ForwardCase>().forward(
        senderId: author,
        beaconId: request,
        recipientIds: [peer],
        preapprove: true,
      );
    },
    'pre-approval revoke' => () async {
      await getIt<ForwardCase>().revokePreapproval(
        edgeId: approvalEdge,
        senderId: author,
      );
    },
    'anchor batch' => () async {
      await getIt<ConstellationAnchorCase>().apply(
        viewerId: owner,
        ops: [
          AnchorApplyOp(
            clientOpId: op,
            kind: AnchorOpKind.upsert,
            target: anchorTarget,
            position: const ConstellationAnchorPosition(
              xUnits: 9.5,
              yUnits: 18.75,
              coordinateSpaceVersion: 1,
            ),
          ),
          if (peerRequest != null)
            AnchorApplyOp(
              clientOpId: '$op-unpin-author',
              kind: AnchorOpKind.delete,
              target: personTarget,
            ),
        ],
      );
    },
    'field arrange apply' => () async {
      final operations = AgentOperationRepository(getIt<TenturaDb>());
      final key = AgentOperationKey(
        grantId: grantId,
        tool: 'tentura_field_arrange',
        operationId: op,
      );
      final claim = await operations.claim(key, {
        'preview_token': previewToken,
      });
      if (claim is! AgentOperationAcquired) {
        throw StateError('Expected fresh claim');
      }
      try {
        await getIt<FieldArrangeCase>().apply(
          viewerId: owner,
          previewToken: previewToken,
          complete: (id) => operations.complete(
            key,
            claim.fence,
            AgentOperationResult({'snapshot_id': id}),
          ),
        );
      } on FieldConflict {
        await operations.releaseForRetry(key, claim.fence);
      }
    },
    'layout snapshot save' => () async {
      await getIt<ConstellationLayoutSnapshotCase>().save(
        viewerId: owner,
        kind: 0,
        reason: 0,
        clientOpId: op,
      );
    },
    'layout snapshot restore' => () async {
      await getIt<ConstellationLayoutSnapshotCase>().restore(
        viewerId: owner,
        snapshotId: snapshot,
        clientOpId: op,
      );
    },
    'tag ops' when tagSnapshots.containsKey(op) => () async {
      await getIt<PeopleTagsCase>().restore(
        ownerId: owner,
        snapshot: tagSnapshots[op]!,
        clientOpId: op,
      );
    },
    'tag ops' => () => getIt<PeopleTagsCase>().applyMembers(
      ownerId: owner,
      clientOpId: op,
      ops: [
        {
          'tagId': tag,
          'personId': phantom,
          'op': 'add',
          'source': kPersonTagSourceManual,
        },
      ],
    ),
    'tag magnet' => () async {
      await getIt<ConstellationTagMagnetCase>().upsert(
        viewerId: owner,
        tagId: tag,
        xUnits: 0,
        yUnits: 0,
        clientOpId: op,
      );
    },
    'auto-tag prefs' => () async {
      await getIt<PeopleTagsCase>().setAutoTagPref(
        ownerId: owner,
        kind: PersonAutoTagKind.values.first.smallintValue,
        showInFilters: true,
      );
    },
    'phantom create' => () async {
      await phantoms.create(ownerId: owner, name: 'Private neighbour');
    },
    'phantom batch create' || 'import' => () async {
      final chunks = isImportAnchor(scenario) ? 3 : 1;
      for (var chunk = 0; chunk < chunks; chunk++) {
        await phantoms.createBatch(
          ownerId: owner,
          contacts: [
            (name: 'Imported neighbour ${chunk + 1}', emails: [], phones: []),
          ],
          keepContacts: false,
          clientOpId: '$op-$chunk',
        );
      }
    },
    'phantom contacts set' => () => phantoms.phantomContactsSet(
      ownerId: owner,
      id: phantom,
      emails: const ['neighbour@example.com'],
      keepContacts: false,
    ),
    'phantom capability label set' => () async {
      await phantoms.setCapabilityLabels(
        ownerId: owner,
        id: phantom,
        slugs: const ['transport'],
      );
    },
    'phantom delete' => () async {
      await phantoms.delete(ownerId: owner, id: phantom);
    },
    'phantom rename' => () async {
      await phantoms.update(ownerId: owner, id: phantom, name: 'Other name');
    },
    'phantom invite batch' => () async {
      await phantoms.phantomInviteEnsureBatch(ownerId: owner, ids: [phantom]);
    },
    'Copy link' || 'New link' => () async {
      await phantoms.saveInvite(
        ownerId: owner,
        id: phantom,
        rotate: side.path == 'New link',
      );
    },
    'notes' => () async {
      await getIt<PersonNoteCase>().upsert(owner, subject, 'Fixture note');
    },
    'avatars' => () => getIt<PrivateAvatarRepositoryPort>().remove(
      ownerId: owner,
      subject: subject,
    ),
    'first-seen writes' =>
      () => getIt<ConstellationNewPeopleRepositoryPort>().recordFirstSeen(
        viewerId: owner,
        peerIds: [peer],
        backfill: false,
      ),
    'hint dismissal' => () async {
      await phantoms.dismissLinkHint(
        ownerId: owner,
        phantomId: phantom,
        userId: peer,
      );
    },
    'merge job' => () => merges.runDue(
      leaseOwner: op,
      clock: DateTime.timestamp,
    ),
    'manual link' when ownerErasure => () async {
      final result = await merges.merge(
        ownerId: owner,
        phantomId: phantom,
        userId: peer,
      );
      // If erasure wins, the merge operation should report the missing
      // phantom through its normal guard result.
      final valid = scenario.first.path == 'manual link'
          ? result is PhantomMerged
          : result == PhantomMergeGuardFailure.inactive;
      if (!valid) throw StateError('Unexpected manual merge result: $result');
    },
    'manual link' => () async {
      await merges.link(ownerId: owner, phantomId: phantom, userId: peer);
    },
    'unmerge' => () async {
      await merges.unmerge(ownerId: owner, phantomId: unmergeTarget);
    },
    'pending-forward recording' => () async {
      await phantoms.forwardRequest(
        ownerId: owner,
        phantomId: phantom,
        beaconId: request,
        note: 'A Request for our neighbour',
      );
    },
    'delivery' => () async {
      final delivery = getIt<PhantomForwardDeliveryCase>();
      if (claimedDelivery) {
        await delivery.deliver([deliveryClaim]);
      } else {
        await delivery.confirm(senderId: owner, id: offer);
      }
    },
    'tie creation' => () async {
      await getIt<PhantomTieCase>().create(
        author: owner,
        from: PersonSubject.user(owner),
        to: subject,
        kind: PhantomTieKind.knowEachOther,
      );
    },
    'tie deletion by author' => () async {
      await getIt<PhantomTieCase>().delete(owner, tie);
    },
    'signup' => () async {
      await getIt<CredentialAuthCase>().resolveOrCreate(
        type: CredentialType.emailOtp,
        identifier: '$op@lock-gate.invalid',
        displayName: 'Fixture joiner',
        inviteId: invitation,
      );
    },
    'invite accept' => () async {
      await getIt<InvitationCase>().acceptAsExisting(
        code: invitation,
        userId: peer,
      );
    },
    'block' => () => getIt<UserBlockCase>().block(
      blockerId: owner,
      blockedId: peer,
      cascadeMode: 0,
    ),
    'unblock' => () => getIt<UserBlockCase>().unblock(
      blockerId: owner,
      blockedId: peer,
    ),
    'account erasure' => () async {
      await getIt<AccountErasureCase>().deleteById(
        id: ownerErasure ? owner : peer,
      );
    },
    'draft deletion' => () async {
      await getIt<BeaconCase>().deleteById(beaconId: draft, userId: owner);
    },
    'votes' => () => getIt<UserTrustEdgeCase>().setUserVote(
      subjectUserId: owner,
      objectUserId: votePeer,
      amount: 1,
    ),
    'ledger' => () => getIt<MutatingUnitOfWorkPort>().run(
      actorUserId: owner,
      action: () async {
        final database = getIt<TenturaDb>();
        final point = ledgerCheckpoint(side);
        final afterProjection = point == LockStepHook.ledgerAfterProjectedPair;
        await database.customStatement(
          "SET LOCAL $ledgerPairCheckpointSetting = '$point'",
        );
        await getIt<TrustLedgerPort>().record([
          if (batchPeers != null && afterProjection)
            LedgerEvidence(
              subjectId: owner,
              objectId: batchPeers.first,
              kind: TrustEvidenceKind.vouch,
              count: 1,
              sourceKey: 'lock-gate:$op:batch-first-pair',
            ),
          LedgerEvidence(
            subjectId: inviteLedger ? invitePair.first : owner,
            objectId: inviteLedger ? invitePair.last : batchPeers?.last ?? peer,
            kind: TrustEvidenceKind.vouch,
            count: 1,
            sourceKey: inviteLedger
                ? 'lock-gate:invite-ledger-${++inviteLedgerWrite}'
                : 'lock-gate:$op',
          ),
        ]);
        // The coordinator records pauses observed while both callers run.
        // This records a visit when the projection reached the point only
        // after the coordinator released the first caller and its SQL gate.
        final reached = await database
            .customSelect(
              "SELECT current_setting('$ledgerPairCheckpointSetting') = 'reached' AS reached",
            )
            .getSingle();
        if (reached.read<bool>('reached')) {
          await getIt<LockStepHook>().pause(point);
        }
      },
    ),
    'closure review' => () => getIt<ClosureCase>().setMark(
      userId: owner,
      beaconId: request,
      expectedEpoch: 1,
      targetId: peer,
      on: true,
    ),
    _ => throw StateError('No action for ${side.path}'),
  };
  return (
    bind(scenario.first, 'first'),
    bind(scenario.second, 'second'),
    owner,
  );
}

String ledgerCheckpoint(ScenarioSide side) =>
    side.checkpoint ?? LockStepHook.ledgerAfterPair;

String? sqlCheckpoint(ScenarioSide side) => switch (side.path) {
  'ledger' => ledgerCheckpoint(side),
  'delivery' when side.checkpoint == deliveryEngagementAfterPair =>
    deliveryEngagementAfterPair,
  'account erasure'
      when side.checkpoint == LockStepHook.erasureAnchorBeforeCursor =>
    LockStepHook.erasureAnchorBeforeCursor,
  'votes' when side.checkpoint == votesAfterSubjectCounter =>
    votesAfterSubjectCounter,
  _ => null,
};

Future<String> _id(
  Connection db,
  String query, [
  Map<String, Object?> parameters = const {},
]) async =>
    (await db.execute(Sql.named(query), parameters: parameters)).single.single!
        as String;
