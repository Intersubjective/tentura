@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/attention_dismissible_sql.dart';
import 'package:tentura_server/data/repository/attention_dispatch_repository.dart';
import 'package:tentura_server/data/repository/beacon_access_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_command_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_repository.dart';
import 'package:tentura_server/data/repository/beacon_lobby_repository.dart';
import 'package:tentura_server/data/repository/beacon_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_notification_context_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_repository.dart';
import 'package:tentura_server/data/repository/bud_anchor_sweep_repository.dart';
import 'package:tentura_server/data/repository/commitment_repository.dart';
import 'package:tentura_server/data/repository/constellation_anchor_repository.dart';
import 'package:tentura_server/data/repository/forward_edge_repository.dart';
import 'package:tentura_server/data/repository/help_offer_repository.dart';
import 'package:tentura_server/data/repository/inbox_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/post_bud_repository.dart';
import 'package:tentura_server/data/repository/post_lock_repository.dart';
import 'package:tentura_server/data/repository/user_block_repository.dart';
import 'package:tentura_server/data/repository/user_repository.dart';
import 'package:tentura_server/domain/entity/post_bud.dart';
import 'package:tentura_server/domain/entity/post_bud_invite_candidate.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/invite_genealogy_repository_port.dart';
import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';
import 'package:tentura_server/domain/use_case/anchor_inherit_operation.dart';
import 'package:tentura_server/domain/use_case/attention_intent_case.dart';
import 'package:tentura_server/domain/use_case/beacon_child_create_case.dart';
import 'package:tentura_server/domain/use_case/bud_anchor_sweep_case.dart';
import 'package:tentura_server/domain/use_case/post_bud_case.dart';
import 'package:tentura_server/domain/use_case/post_close_operation.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/forward_contact_probe.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/mocks/invite_seed_prompt_repository_mock.dart';

/// Budding C3: `beaconBudFromPost` and `postBudInviteCandidates`
/// (`PostBudCase`, Arch §4.2) with real repositories and real attention
/// dispatch.
///
/// `_post` (author `_author`) admits everyone below through forward edges
/// except `_outsider`:
/// - `_budder` buds from their own message `_budderMsg`;
/// - `_warm` is a first responder (and writes), `_cold` is forward-visible
///   to the budder, `_hidden` is not (and arrived through the budder);
/// - `_paused` is availability-paused, `_blocked` is blocked with the
///   budder, `_invited` already holds a pending invite from the budder for
///   this Post.
const _author = 'Upbud3author';
const _budder = 'Upbud3budder';
const _warm = 'Upbud3warm01';
const _cold = 'Upbud3cold01';
const _hidden = 'Upbud3hidden';
const _paused = 'Upbud3paused';
const _blocked = 'Upbud3blockd';
const _invited = 'Upbud3invitd';
const _outsider = 'Upbud3outsdr';
const _users = [
  _author,
  _budder,
  _warm,
  _cold,
  _hidden,
  _paused,
  _blocked,
  _invited,
  _outsider,
];

const _post = 'Bpbud3post01';
const _otherChild = 'Bpbud3other1';

const _rootMsg = 'Rpbud3root01';
const _budderMsg = 'Rpbud3budd01';
const _warmMsg = 'Rpbud3warm01';

const _edgeToWarm = 'Fpbud3e02';
const _edgeToCold = 'Fpbud3e03';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_POST_BUD_CASE_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_post_bud_case',
  );
  final pgSkip = await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }

  group('PostBudCase', () {
    late DisposablePgWriterSession session;
    late Connection writer;
    late TenturaDb database;
    late PostBudCase buds;
    late BudAnchorSweepCase anchorSweep;

    setUpAll(() async {
      session = await setUpDisposablePgWriter(target: target);
      writer = session.writer;
      database = openDisposablePgDatabase(target);
      final env = target.databaseEnv;
      final logger = Logger('PostBudCasePgTest');
      final attention = TransactionalAttentionCase(
        MutatingUnitOfWork(database),
        AttentionDispatchRepository(database, logger),
      );
      final room = BeaconRoomRepository(database);
      final notificationContext = BeaconRoomNotificationContextRepository(
        room,
        database,
        HelpOfferRepository(database),
        CommitmentRepository(database),
      );
      final intents = AttentionIntentCase(
        notificationContext,
        UserRepository(
          env,
          database,
          _UnusedGenealogy(),
          InviteSeedPromptRepositoryMock(),
        ),
        BeaconAccessRepository(database),
        UserBlockRepository(env, database),
      );
      final postBud = PostBudRepository(
        database,
        _Visibility({_cold, _budder}),
      );
      final beacons = BeaconRepository(database);
      final anchorSweepPort = BudAnchorSweepRepository(database);
      anchorSweep = BudAnchorSweepCase(
        anchorSweepPort,
        AnchorInheritOperation(
          ConstellationAnchorRepository(database),
          anchorSweepPort,
        ),
        env: env,
        logger: logger,
      );
      buds = PostBudCase(
        BeaconChildCreateCase(
          beacons,
          BeaconHierarchyRepository(database),
          BeaconHierarchyCommandRepository(database),
          BeaconAccessRepository(database),
          notificationContext,
          attentionIntents: intents,
          attention: attention,
          postLock: PostLockRepository(database),
          postBud: postBud,
          env: env,
          logger: logger,
        ),
        postBud,
        ForwardEdgeRepository(database),
        InboxRepository(database),
        intents,
        PostCloseOperation(beacons),
        anchorSweep,
      );
    });

    setUp(() async {
      await _seed(writer);
    });

    tearDownAll(() async {
      await tearDownDisposablePgWriter(session: session, drift: database);
    });

    Future<PostBudResult> bud({
      String actor = _budder,
      String source = _budderMsg,
      String commandId = 'cmd-c3-1',
      String title = 'Move the piano',
      List<PostBudInvitee> invitees = const [],
      bool closePost = false,
    }) => buds.budFromPost(
      actorUserId: actor,
      postId: _post,
      sourceMessageId: source,
      clientCommandId: commandId,
      title: title,
      description: 'Saturday, two people',
      invitees: invitees,
      closePost: closePost,
    );

    Map<String, PostBudInviteOutcome> outcomes(PostBudResult result) => {
      for (final i in result.invitees) i.userId: i.outcome,
    };

    test(
      'a bud uses its own Questions audience, unread counts and hierarchy recipients',
      () async {
        const bob = _warm;
        const carol = _cold;
        const kira = _hidden;
        const circleViewer = _outsider;
        const standalone = 'Bpbud3solo01';
        final result = await buds.budFromPost(
          actorUserId: _author,
          postId: _post,
          sourceMessageId: _rootMsg,
          clientCommandId: 'cmd-bud-questions',
          title: 'Move the piano',
          isDiscoverable: true,
        );
        expect(result.outcome, 'created');
        final child = result.childBeaconId!;
        final lobby = BeaconLobbyRepository(database);

        await writer.execute(
          Sql.named('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, is_discoverable, published_at)
SELECT @standalone, user_id, title, description, status, kind,
       is_discoverable, published_at
FROM public.beacon WHERE id = @child
'''),
          parameters: {'standalone': standalone, 'child': child},
        );
        await writer.execute('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES ('$circleViewer', '$_author', 1), ('$_author', '$circleViewer', 1)
''');

        Future<void> question(String beacon, String scope, String author) =>
            writer.execute(
              Sql.named('''
INSERT INTO public.beacon_room_message (beacon_id, author_id, body, thread_item_id)
VALUES (@beacon, @author, 'When should we meet?', @scope)
'''),
              parameters: {'beacon': beacon, 'author': author, 'scope': scope},
            );

        final scopes = <String, String>{};
        for (final beacon in [child, standalone]) {
          await writer.execute(
            Sql.named('''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@beacon, '$_author', '$bob')
'''),
            parameters: {'beacon': beacon},
          );
          await writer.execute(
            Sql.named('''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, message, status)
VALUES (@beacon, '$carol', 'I can help', 0)
'''),
            parameters: {'beacon': beacon},
          );
          final scope = scopes[beacon] = await lobby.ensureLobby(
            beaconId: beacon,
            authorId: _author,
          );
          await writer.execute(
            Sql.named('''
INSERT INTO public.beacon_room_message (beacon_id, author_id, body)
VALUES (@beacon, '$_author', 'The piano is ready to move')
'''),
            parameters: {'beacon': beacon},
          );
          await question(beacon, scope, _author);
        }

        Future<Set<String>> audience(String beacon) async => {
          for (final member in await lobby.audience(beacon)) member.userId,
        };
        Future<Map<String, int>> accessLevels(String beacon) async {
          final rows = await writer.execute(
            Sql.named('''
SELECT user_id, access FROM public.questions_access_levels(@beacon, @viewers::text[])
'''),
            parameters: {
              'beacon': beacon,
              'viewers': [_author, bob, carol, kira, circleViewer],
            },
          );
          return {for (final row in rows) row[0]! as String: row[1]! as int};
        }

        Future<int> unread(String beacon, String viewer) async {
          final rows = await writer.execute(
            Sql.named(
              'SELECT public.request_unread_message_count(@viewer, @beacon)',
            ),
            parameters: {'beacon': beacon, 'viewer': viewer},
          );
          return rows.single.single! as int;
        }

        expect(await audience(child), {_author, bob, carol});
        final standaloneLevels = await accessLevels(standalone);
        expect(standaloneLevels, {
          _author: 2,
          bob: 2,
          carol: 2,
          kira: 0,
          circleViewer: 2,
        });
        expect(await accessLevels(child), standaloneLevels);
        expect(await unread(standalone, kira), 0);
        expect(await unread(child, kira), await unread(standalone, kira));
        // A forward includes Questions unread without admitting Bob to General.
        expect(await unread(standalone, bob), 1);
        expect(await unread(child, bob), await unread(standalone, bob));

        final recipients = await writer.execute(
          Sql.named(
            'SELECT unnest(public.realtime_beacon_hierarchy_recipients(@child))',
          ),
          parameters: {'child': child},
        );

        // Let Kira discover both Requests so she can post without a direct grant.
        await writer.execute('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES ('$kira', '$_author', 1), ('$_author', '$kira', 1)
''');
        expect((await accessLevels(child))[kira], 2);
        for (final beacon in [child, standalone]) {
          expect(await audience(beacon), {_author, bob, carol});
          await question(beacon, scopes[beacon]!, kira);
          expect(await audience(beacon), {_author, bob, carol, kira});
          await question(beacon, scopes[beacon]!, circleViewer);
          expect(await audience(beacon), {
            _author,
            bob,
            carol,
            kira,
            circleViewer,
          });
        }

        expect(
          {for (final row in recipients) row.single},
          allOf(containsAll([_author, bob]), isNot(contains(kira))),
        );
      },
    );

    test('budding gives access, pins and receipts to invitees', () async {
      final result = await bud(
        invitees: const [
          PostBudInvitee(userId: _warm, note: '  You have a van  '),
          PostBudInvitee(userId: _cold),
          PostBudInvitee(userId: _author, note: ''),
        ],
      );

      expect(result.outcome, 'created');
      // After commit, the anchor inheritance sweep is nudged (C8).
      expect(anchorSweep.consumeNudge(), isTrue);
      final child = result.childBeaconId!;
      expect(
        [for (final i in result.invitees) i.userId],
        [
          _warm,
          _cold,
          _author,
        ],
      );
      expect(
        result.invitees.map((i) => i.outcome),
        everyElement(PostBudInviteOutcome.invited),
      );

      final childRow = await writer.execute(
        Sql.named(
          'SELECT parent_beacon_id, is_discoverable, title FROM public.beacon '
          'WHERE id = @c',
        ),
        parameters: {'c': child},
      );
      expect(childRow.single[0], _post);
      expect(childRow.single[1], isFalse);
      expect(childRow.single[2], 'Move the piano');

      // Invites: provenance, note only on the invite.
      final invites = await _invites(writer, child);
      expect(invites.keys.toSet(), {_warm, _cold, _author});
      expect(invites[_warm]!.warm, isTrue);
      expect(invites[_author]!.warm, isTrue);
      expect(invites[_cold]!.warm, isFalse);
      expect(invites[_warm]!.arrival, _edgeToWarm);
      expect(invites[_cold]!.arrival, _edgeToCold);
      expect(invites[_author]!.arrival, isNull);
      expect(invites[_warm]!.note, 'You have a van');
      expect(invites[_cold]!.note, isNull);
      expect(invites[_author]!.note, isNull);
      for (final invite in invites.values) {
        expect(invite.status, 0);
        expect(invite.inviter, _budder);
        expect(invite.sourcePost, _post);
      }

      // Delivery edges budder -> invitee on the child, no parent edge, empty
      // note, sweep exemption only for warm invitees.
      final edges = await _childEdges(writer, child);
      expect(edges.keys.toSet(), {_warm, _cold, _author});
      for (final entry in edges.entries) {
        expect(entry.value.sender, _budder);
        expect(entry.value.parentEdgeId, isNull);
        expect(entry.value.note, '');
        expect(entry.value.id, invites[entry.key]!.forwardEdgeId);
      }
      expect(edges[_warm]!.exempt, isTrue);
      expect(edges[_author]!.exempt, isTrue);
      expect(edges[_cold]!.exempt, isFalse);

      // The invitee's inbox row is pinned in «Для вас».
      for (final invitee in [_warm, _cold, _author]) {
        expect(
          await _eligiblePinned(writer, invitee),
          contains(child),
          reason: invitee,
        );
      }

      // One notice with the title snapshot and the invite count.
      final notices = await _childCreatedNotices(writer);
      expect(notices, hasLength(1));
      expect(notices.single['title'], 'Move the piano');
      expect(notices.single['invitedCount'], 3);

      // Each invitee gets an invitation. The Request author gets one creation
      // receipt even when the Post's author is a different person.
      final receipts = await _receipts(writer);
      expect(receipts.map((r) => r.account).toSet(), {
        _warm,
        _cold,
        _author,
        _budder,
      });
      expect(receipts, hasLength(4));
      for (final receipt in receipts) {
        expect(receipt.beaconId, child);
        if (receipt.account == _budder) {
          expect(receipt.presentationKey, 'post_request_created');
          expect(receipt.sourceEventKey, 'post_request_created:$child');
          continue;
        }
        expect(receipt.kind, 'authorInviteReceived');
        expect(
          receipt.sourceEventKey,
          'author_invite:${invites[receipt.account]!.id}',
        );
      }

      // The Post stays open without closePost.
      expect(await _postStatus(writer), BeaconStatus.open.smallintValue);

      final access = <String, List<Object?>>{};
      for (final viewer in [_warm, _cold, _author, _hidden]) {
        final rows = await writer.execute(
          Sql.named('''
SELECT public.beacon_effective_admission(@p, @v),
     EXISTS (
       SELECT 1 FROM public.beacon_forward_edge
       WHERE beacon_id = @c AND recipient_id = @v
         AND cancelled_at IS NULL AND NOT recipient_rejected
     ),
     public.beacon_access_reasons(@c, @v),
     public.beacon_can_read_content(@c, @v),
     EXISTS (SELECT 1 FROM public.beacon_readable_ids(@v, ARRAY[@c]::text[])),
     public.beacon_can_read_involvement(@c, @v)
'''),
          parameters: {'p': _post, 'c': child, 'v': viewer},
        );
        access[viewer] = rows.single.toList();
      }
      final snapshotWriters = [
        for (final path in [
          'lib/domain/port/post_bud_port.dart',
          'lib/data/repository/post_bud_repository.dart',
        ])
          if (RegExp(
            r'\bwriteObservers\s*\(',
          ).hasMatch(File(path).readAsStringSync()))
            path,
      ];
      expect(
        {
          'access (Post admission, active forward, reasons, content, list, involvement)':
              access,
          'snapshot writer declared': snapshotWriters,
        },
        {
          'access (Post admission, active forward, reasons, content, list, involvement)':
              {
                for (final viewer in [_warm, _cold, _author])
                  viewer: [
                    true,
                    true,
                    BeaconAccessReason.forwarded.bit,
                    true,
                    true,
                    true,
                  ],
                _hidden: [true, false, 0, false, false, false],
              },
          'snapshot writer declared': isEmpty,
        },
      );
    });

    test(
      'invitations sent while budding are invitations from the moment their '
      'edges are inserted, unlike an ordinary forward of the new Request',
      () async {
        await installForwardKindTimeline(writer);
        addTearDown(() => removeForwardKindTimeline(writer));

        final child = (await bud(
          invitees: const [
            PostBudInvitee(userId: _warm),
            PostBudInvitee(userId: _cold),
          ],
        )).childBeaconId!;
        await ForwardEdgeRepository(database).createBatch(
          beaconId: child,
          senderId: _budder,
          recipientIds: [_outsider],
          batchId: 'Xpbud3plain1',
          noteForRecipient: (_) => 'Could you help?',
        );

        final edges = await _childEdges(writer, child);
        expect(edges.keys.toSet(), {_warm, _cold, _outsider});
        expect(edges[_cold]!.exempt, isFalse, reason: 'the flag is no marker');
        for (final invitee in [_warm, _cold]) {
          final edgeId = edges[invitee]!.id;
          expect(await forwardKindTimeline(writer, edgeId), [
            ('edge', authorInvitation),
            ('invite', authorInvitation),
          ], reason: invitee);
          expect(await forwardKind(writer, edgeId), authorInvitation);
        }
        final ordinary = edges[_outsider]!.id;
        expect(await forwardKindTimeline(writer, ordinary), [
          ('edge', ordinaryForward),
        ]);
        expect(await forwardKind(writer, ordinary), ordinaryForward);
      },
    );

    test('replay returns an identical result and writes no new rows', () async {
      const invitees = [
        PostBudInvitee(userId: _warm, note: 'van'),
        PostBudInvitee(userId: _hidden),
      ];
      final first = await bud(invitees: invitees);
      final before = await _rowCounts(writer);

      final second = await bud(invitees: invitees);

      expect(second.outcome, first.outcome);
      expect(second.childBeaconId, first.childBeaconId);
      expect(outcomes(second), outcomes(first));
      expect(await _rowCounts(writer), before);
    });

    test('replay works after closePost', () async {
      const invitees = [PostBudInvitee(userId: _warm)];
      final first = await bud(
        actor: _author,
        source: _rootMsg,
        invitees: invitees,
        closePost: true,
      );
      expect(await _postStatus(writer), BeaconStatus.closed.smallintValue);

      final second = await bud(
        actor: _author,
        source: _rootMsg,
        invitees: invitees,
        closePost: true,
      );

      expect(second.childBeaconId, first.childBeaconId);
      expect(outcomes(second), outcomes(first));
    });

    test(
      'closePost closes the Post with a notice pointing at the child',
      () async {
        final result = await bud(
          actor: _author,
          source: _rootMsg,
          closePost: true,
        );
        expect(await _postStatus(writer), BeaconStatus.closed.smallintValue);
        final closed = await writer.execute(
          Sql.named(
            "SELECT system_payload->>'childBeaconId' "
            'FROM public.beacon_room_message '
            'WHERE beacon_id = @p AND system_message_kind = 5',
          ),
          parameters: {'p': _post},
        );
        expect(closed.single[0], result.childBeaconId);
        expect(await _childCreatedNotices(writer), hasLength(1));
      },
    );

    test(
      'author budding and closing a Post timestamps the closure after Request '
      'creation and preserves their order in room history',
      () async {
        final result = await bud(
          actor: _author,
          source: _rootMsg,
          closePost: true,
        );
        final history = await BeaconRoomRepository(database).listMessages(
          beaconId: _post,
        );
        final created = history.singleWhere(
          (message) =>
              message.hierarchyNoticeIdentity ==
              'child_created:${result.childBeaconId}',
        );
        final closed = history.singleWhere(
          (message) => message.systemMessageKind == 5,
        );

        expect(
          closed.createdAt.dateTime.isAfter(created.createdAt.dateTime),
          isTrue,
          reason:
              'Closure must be strictly later than Request creation: '
              'created=${created.createdAt.dateTime}, '
              'closed=${closed.createdAt.dateTime}',
        );
        // History is returned newest first; read it oldest first for the
        // chronological sequence shown in the conversation.
        expect(
          history.reversed
              .where(
                (message) =>
                    message.id == created.id || message.id == closed.id,
              )
              .map((message) => message.id),
          [created.id, closed.id],
        );
      },
    );

    // #666: the two notices of one bud share the transaction's now(); the
    // «closed» one must still come after «made the request».
    test('the closed notice comes after the made-the-request notice', () async {
      await bud(actor: _author, source: _rootMsg, closePost: true);
      final rows = await writer.execute(
        Sql.named(
          'SELECT system_message_kind FROM public.beacon_room_message '
          'WHERE beacon_id = @p AND system_message_kind IS NOT NULL '
          'ORDER BY created_at DESC, id DESC LIMIT 2',
        ),
        parameters: {'p': _post},
      );
      // Newest first: the close notice (kind 5), then the bud notice.
      expect(rows.first[0], 5);
      expect(rows.last[0], isNot(5));
    });

    test(
      'a non-author close request returns a dedicated error without creating a Request',
      () async {
        final before = await _rowCounts(writer);
        // Match by runtime name until the new exception exists, so this test
        // fails on the observed error rather than a missing import.
        // 1351 is the next append-only Beacon wire code after postLifetimeExtend.
        await expectLater(
          bud(commandId: 'member-close', closePost: true),
          throwsA(
            isA<ExceptionBase>()
                .having(
                  (error) => error.runtimeType.toString(),
                  'close refusal type',
                  'PostCloseForbiddenException',
                )
                .having(
                  (error) => error.code.codeNumber,
                  'close refusal wire code',
                  1351,
                )
                .having(
                  (error) => error.toMap['extensions'],
                  'serialized error code',
                  containsPair('code', '1351'),
                ),
          ),
        );
        expect(await _postStatus(writer), BeaconStatus.open.smallintValue);
        expect(await _rowCounts(writer), before);
        final refusedChildren = await writer.execute(
          Sql.named(
            'SELECT id FROM public.beacon WHERE parent_beacon_id = @post',
          ),
          parameters: {'post': _post},
        );
        expect(refusedChildren, isEmpty);

        // The same member can create a Request when they leave the Post open.
        final memberBud = await bud(
          commandId: 'member-leave-open',
          closePost: false,
        );
        expect(memberBud.outcome, 'created');
        expect(memberBud.childBeaconId, isNotNull);
        final memberChild = await writer.execute(
          Sql.named(
            'SELECT user_id, parent_beacon_id FROM public.beacon WHERE id = @id',
          ),
          parameters: {'id': memberBud.childBeaconId},
        );
        expect(memberChild.single, [_budder, _post]);
        expect(await _postStatus(writer), BeaconStatus.open.smallintValue);

        final authorBud = await bud(
          actor: _author,
          source: _rootMsg,
          commandId: 'author-close',
          closePost: true,
        );
        expect(authorBud.outcome, 'created');
        expect(authorBud.childBeaconId, isNotNull);
        final authorChild = await writer.execute(
          Sql.named(
            'SELECT user_id, parent_beacon_id FROM public.beacon WHERE id = @id',
          ),
          parameters: {'id': authorBud.childBeaconId},
        );
        expect(authorChild.single, [_author, _post]);
        expect(await _postStatus(writer), BeaconStatus.closed.smallintValue);
      },
    );

    test(
      'a different input under the same clientCommandId conflicts',
      () async {
        await bud(invitees: const [PostBudInvitee(userId: _warm)]);
        await expectLater(
          bud(invitees: const [PostBudInvitee(userId: _cold)]),
          throwsA(isA<BeaconChildCommandConflictException>()),
        );
        await expectLater(
          bud(
            invitees: const [PostBudInvitee(userId: _warm)],
            closePost: true,
          ),
          throwsA(isA<BeaconChildCommandConflictException>()),
        );
      },
    );

    test('per-invitee failures do not fail the bud', () async {
      final result = await bud(
        invitees: const [
          PostBudInvitee(userId: _hidden),
          PostBudInvitee(userId: _paused),
          PostBudInvitee(userId: _blocked),
          PostBudInvitee(userId: _invited),
          PostBudInvitee(userId: _outsider),
          PostBudInvitee(userId: _budder),
          PostBudInvitee(userId: _warm),
          PostBudInvitee(userId: _warm),
          PostBudInvitee(userId: '  '),
        ],
      );

      expect(outcomes(result), {
        _hidden: PostBudInviteOutcome.notEligible,
        _paused: PostBudInviteOutcome.recipientPaused,
        _blocked: PostBudInviteOutcome.blocked,
        _invited: PostBudInviteOutcome.alreadyInvited,
        _outsider: PostBudInviteOutcome.notEligible,
        _budder: PostBudInviteOutcome.notEligible,
        _warm: PostBudInviteOutcome.invited,
      });
      expect(result.invitees, hasLength(7));
      final child = result.childBeaconId!;
      expect((await _invites(writer, child)).keys, [_warm]);
      expect((await _childEdges(writer, child)).keys, [_warm]);
      expect((await _childCreatedNotices(writer)).single['invitedCount'], 1);
      expect(
        (await _receipts(writer)).map((r) => (r.account, r.presentationKey)),
        unorderedEquals([
          (_budder, 'post_request_created'),
          (_warm, 'author_invite_received'),
        ]),
      );
    });

    test('the Post author may bud from the root message', () async {
      final result = await bud(
        actor: _author,
        source: _rootMsg,
        invitees: const [PostBudInvitee(userId: _budder)],
      );
      expect(outcomes(result), {_budder: PostBudInviteOutcome.invited});
      final invites = await _invites(writer, result.childBeaconId!);
      expect(invites[_budder]!.warm, isFalse);
    });

    test("budding from someone else's message is rejected", () async {
      await expectLater(
        bud(source: _warmMsg),
        throwsA(isA<BudSourceNotOwnMessageException>()),
      );
      expect(await _invitesCount(writer), 1, reason: 'only the seeded one');
    });

    test('a draft Post is rejected', () async {
      await writer.execute(
        'UPDATE public.beacon SET status = '
        '${BeaconStatus.draft.smallintValue} '
        "WHERE id = '$_post'",
      );
      await expectLater(
        bud(invitees: const [PostBudInvitee(userId: _warm)]),
        throwsA(isA<PostNotOpenException>()),
      );
    });

    group('inviteCandidates', () {
      test('lists E(P) minus the caller, writers first', () async {
        final candidates = await buds.inviteCandidates(
          actorUserId: _budder,
          postId: _post,
        );
        final ids = [for (final c in candidates) c.userId];
        expect(ids.toSet(), {
          _author,
          _warm,
          _cold,
          _hidden,
          _paused,
          _blocked,
          _invited,
        });
        // Writers (the author and _warm) first, then by id.
        expect(ids.take(2), [_author, _warm]);
        expect(ids.skip(2).toList(), [..._sorted(ids.skip(2))]);

        final byId = {for (final c in candidates) c.userId: c};
        expect(byId[_warm]!.warm, isTrue);
        expect(byId[_warm]!.reason, PostBudInviteReason.eligible);
        expect(byId[_warm]!.pretick, isTrue, reason: 'replied to the budder');
        expect(byId[_hidden]!.reason, PostBudInviteReason.notVisible);
        expect(byId[_blocked]!.reason, PostBudInviteReason.blocked);
        expect(byId[_paused]!.reason, PostBudInviteReason.recipientPaused);
        expect(byId[_invited]!.reason, PostBudInviteReason.alreadyInvited);
      });

      test('hides viaUserId when it is the caller', () async {
        final candidates = await buds.inviteCandidates(
          actorUserId: _budder,
          postId: _post,
        );
        final byId = {for (final c in candidates) c.userId: c};
        expect(byId[_hidden]!.viaUserId, isNull, reason: 'arrived via budder');
        expect(byId[_cold]!.viaUserId, _author);
        expect(byId[_author]!.viaUserId, isNull);
      });

      test('a non-member is forbidden', () async {
        await expectLater(
          buds.inviteCandidates(actorUserId: _outsider, postId: _post),
          throwsA(isA<BeaconChildCreateForbiddenException>()),
        );
      });
    });
  });
}

List<String> _sorted(Iterable<String> ids) => ids.toList()..sort();

typedef _InviteRow = ({
  String id,
  String inviter,
  String? sourcePost,
  String? forwardEdgeId,
  String? arrival,
  bool warm,
  String? note,
  int status,
});

Future<Map<String, _InviteRow>> _invites(
  Connection writer,
  String child,
) async {
  final rows = await writer.execute(
    Sql.named(
      'SELECT invitee_id, id, inviter_id, source_post_id, forward_edge_id, '
      'arrival_post_edge_id, warm, note, status '
      'FROM public.beacon_author_invite WHERE beacon_id = @c '
      'ORDER BY invitee_id',
    ),
    parameters: {'c': child},
  );
  return {
    for (final r in rows)
      r[0]! as String: (
        id: r[1]! as String,
        inviter: r[2]! as String,
        sourcePost: r[3] as String?,
        forwardEdgeId: r[4] as String?,
        arrival: r[5] as String?,
        warm: r[6]! as bool,
        note: r[7] as String?,
        status: r[8]! as int,
      ),
  };
}

Future<int> _invitesCount(Connection writer) async {
  final rows = await writer.execute(
    'SELECT count(*)::int FROM public.beacon_author_invite',
  );
  return rows.single.single! as int;
}

typedef _EdgeRow = ({
  String id,
  String sender,
  String? parentEdgeId,
  String note,
  bool exempt,
});

Future<Map<String, _EdgeRow>> _childEdges(
  Connection writer,
  String child,
) async {
  final rows = await writer.execute(
    Sql.named(
      'SELECT recipient_id, id, sender_id, parent_edge_id, note, '
      'contact_sweep_exempt FROM public.beacon_forward_edge '
      'WHERE beacon_id = @c ORDER BY recipient_id',
    ),
    parameters: {'c': child},
  );
  return {
    for (final r in rows)
      r[0]! as String: (
        id: r[1]! as String,
        sender: r[2]! as String,
        parentEdgeId: r[3] as String?,
        note: r[4]! as String,
        exempt: r[5]! as bool,
      ),
  };
}

Future<Set<String>> _eligiblePinned(Connection writer, String viewer) async {
  final rows = await writer.execute(
    'WITH ${AttentionDismissibleSql.prelude} '
    'SELECT beacon_id FROM eligible_pinned',
    parameters: [viewer],
  );
  return {for (final r in rows) r[0]! as String};
}

Future<List<Map<String, Object?>>> _childCreatedNotices(
  Connection writer,
) async {
  final rows = await writer.execute(
    Sql.named(
      'SELECT system_payload::text FROM public.beacon_room_message '
      "WHERE beacon_id = @p AND hierarchy_notice_identity LIKE 'child_created:%'",
    ),
    parameters: {'p': _post},
  );
  return [
    for (final r in rows)
      (jsonDecode(r.single! as String) as Map).cast<String, Object?>(),
  ];
}

typedef _Receipt = ({
  String account,
  String? beaconId,
  String kind,
  String sourceEventKey,
  String? presentationKey,
});

Future<List<_Receipt>> _receipts(Connection writer) async {
  final rows = await writer.execute(
    'SELECT account_id, beacon_id, kind, source_event_key, presentation_key '
    'FROM public.notification_outbox ORDER BY account_id',
  );
  return [
    for (final r in rows)
      (
        account: r[0]! as String,
        beaconId: r[1] as String?,
        kind: r[2]! as String,
        sourceEventKey: r[3]! as String,
        presentationKey: r[4] as String?,
      ),
  ];
}

Future<int> _postStatus(Connection writer) async {
  final rows = await writer.execute(
    "SELECT status FROM public.beacon WHERE id = '$_post'",
  );
  return rows.single.single! as int;
}

Future<List<int>> _rowCounts(Connection writer) async {
  final rows = await writer.execute('''
SELECT
  (SELECT count(*)::int FROM public.beacon),
  (SELECT count(*)::int FROM public.beacon_child_commands),
  (SELECT count(*)::int FROM public.beacon_author_invite),
  (SELECT count(*)::int FROM public.beacon_forward_edge),
  (SELECT count(*)::int FROM public.beacon_room_message),
  (SELECT count(*)::int FROM public.notification_outbox),
  (SELECT count(*)::int FROM public.inbox_item)
''');
  return [for (final v in rows.single) v! as int];
}

Future<void> _seed(Connection writer) async {
  await writer.execute('''
TRUNCATE TABLE
  public.beacon_hierarchy_deliveries,
  public.beacon_hierarchy_events,
  public.attention_channel_delivery,
  public.notification_outbox,
  public.attention_occurrence_recipient,
  public.attention_occurrence,
  public.beacon_child_commands,
  public.beacon_promotions,
  public.beacon_author_invite,
  public.post_first_response,
  public.user_availability,
  public.user_block,
  public.inbox_item,
  public.beacon_room_message,
  public.beacon_forward_edge,
  public.beacon_participant,
  public.beacon,
  public."user"
CASCADE
''');
  for (var i = 0; i < _users.length; i++) {
    await writer.execute(
      Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
      parameters: {'id': _users[i], 'key': pgTestPublicKey('pbud3', i + 1)},
    );
  }
  await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, forward_policy,
   is_discoverable, published_at)
VALUES ('$_post', '$_author', '', '', 0, 1, 1, false, now())
''');
  await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status, published_at)
VALUES ('$_otherChild', '$_budder', 'Earlier', '', 0, now())
''');

  // Forward edges admit the recipients (m0210); later edges are younger.
  var minutesAgo = 100;
  Future<void> edge(String id, String sender, String recipient) =>
      writer.execute('''
INSERT INTO public.beacon_forward_edge
  (id, beacon_id, sender_id, recipient_id, created_at)
VALUES ('$id', '$_post', '$sender', '$recipient',
        now() - interval '${minutesAgo--} minutes')
''');
  await edge('Fpbud3e01', _author, _budder);
  await edge(_edgeToWarm, _author, _warm);
  await edge(_edgeToCold, _author, _cold);
  await edge('Fpbud3e04', _budder, _hidden);
  await edge('Fpbud3e05', _author, _paused);
  await edge('Fpbud3e06', _author, _blocked);
  await edge('Fpbud3e07', _author, _invited);

  await writer.execute('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES ('$_blocked', '$_budder', '$_blocked')
''');
  await writer.execute('''
INSERT INTO public.user_availability (user_id, resume_on)
VALUES ('$_paused', public.utc_today() + 3)
''');
  await writer.execute('''
INSERT INTO public.beacon_room_message
  (id, beacon_id, author_id, body, reply_to_message_id)
VALUES
  ('$_rootMsg', '$_post', '$_author', 'Who has a van?', NULL),
  ('$_budderMsg', '$_post', '$_budder', 'I could organise the move', NULL),
  ('$_warmMsg', '$_post', '$_warm', 'I have a van', '$_budderMsg')
''');
  await writer.execute('''
INSERT INTO public.post_first_response (beacon_id, user_id, source_kind, source_id)
VALUES ('$_post', '$_warm', 1, '$_warmMsg')
''');
  await writer.execute('''
INSERT INTO public.beacon_author_invite
  (id, beacon_id, inviter_id, invitee_id, source_post_id, warm, status)
VALUES ('BIpbud3inv01', '$_otherChild', '$_budder', '$_invited', '$_post',
        false, 0)
''');
}

final class _UnusedGenealogy extends Fake
    implements InviteGenealogyRepositoryPort {}

/// Forward visibility of the budder: only [visible] peers pass.
final class _Visibility extends Fake implements PersonVisibilityRepositoryPort {
  _Visibility(this.visible);

  final Set<String> visible;

  @override
  Future<Set<String>> personVisiblePeerIds({
    required String viewerId,
    required Iterable<String> peerIds,
    required String context,
  }) async => peerIds.where(visible.contains).toSet();
}
