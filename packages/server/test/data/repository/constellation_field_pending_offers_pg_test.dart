@Tags(['pg'])
library;

import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/mutation/mutation_notification_preferences.dart';
import 'package:tentura_server/api/controllers/graphql/query/query_constellation_field.dart';
import 'package:tentura_server/api/controllers/graphql/query/query_constellation_field_requests.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/attention_dispatch_repository.dart';
import 'package:tentura_server/data/repository/attention_system_settlement_repository.dart';
import 'package:tentura_server/data/repository/beacon_access_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_repository.dart';
import 'package:tentura_server/data/repository/beacon_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_notification_context_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_repository.dart';
import 'package:tentura_server/data/repository/commitment_repository.dart';
import 'package:tentura_server/data/repository/constellation_field_repository.dart';
import 'package:tentura_server/data/repository/constellation_field_requests_repository.dart';
import 'package:tentura_server/data/repository/coordination_repository.dart';
import 'package:tentura_server/data/repository/help_offer_repository.dart';
import 'package:tentura_server/data/repository/inbox_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/notification_preference_repository.dart';
import 'package:tentura_server/data/repository/person_capability_event_repository.dart';
import 'package:tentura_server/data/repository/user_availability_repository.dart';
import 'package:tentura_server/data/repository/user_profile_batch_lookup.dart';
import 'package:tentura_server/data/repository/user_repository.dart';
import 'package:tentura_server/data/repository/vote_user_friendship_lookup.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/port/invite_genealogy_repository_port.dart';
import 'package:tentura_server/domain/use_case/attention_intent_case.dart';
import 'package:tentura_server/domain/use_case/capability_case.dart';
import 'package:tentura_server/domain/use_case/commitment_query_case.dart';
import 'package:tentura_server/domain/use_case/constellation_field_case.dart';
import 'package:tentura_server/domain/use_case/constellation_field_requests_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/domain/use_case/notification_preference_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/constellation_anchor_batch_fixture.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/fake_beacon_access_guard.dart';
import '../../support/fake_user_block_repository.dart';
import '../../support/mocks/invite_seed_prompt_repository_mock.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/query_counter.dart';

const _author = 'Ufieldoffers01';
const _reader = 'Ufieldoffers02';

// Offerers, in id order.
const _ann = 'Ufieldoffers03';
const _bob = 'Ufieldoffers04';
const _cat = 'Ufieldoffers05';
const _dan = 'Ufieldoffers06';

const _request = 'Bfieldoffers01';
const _otherRequest = 'Bfieldoffers02';
const _post = 'Bfieldoffers03';

const _open = 0;
const _wrappingUp = 5;
const _closed = 6;
const _needsMoreHelp = 7;
const _enoughHelp = 8;

const _ordinary = 0;
const _backup = 1;

const _pendingKey = 'pendingHelpOfferUserIds';
const _mutedKey = 'viewerMuted';

// The Field resolvers run on real PostgreSQL rows, policies, repositories and
// wire mappers. Offers that depend on an answer or an obligation go through the
// real offer and coordination use cases; the other states are plain rows, so
// each one isolates a single reason for an offer to be pending or not.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_FIELD_OFFERS_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_field_offers',
  );
  final unavailable = await pgSkipReason(target);
  if (unavailable != null) {
    test('Postgres unavailable', () {}, skip: unavailable);
    return;
  }

  late DisposablePgWriterSession session;
  late TenturaDb db;
  late QueryConstellationField full;
  late QueryConstellationFieldRequests targeted;
  late MutationNotificationPreferences mute;
  late _OfferCases offers;
  final counter = QueryCounter();
  final logger = Logger('FieldPendingOffersPgTest');

  setUpAll(() async {
    session = await setUpDisposablePgWriter(
      target: target,
      createPgmer2Extension: true,
    );
    final env = target.databaseEnv;
    db = TenturaDb(env, scopeInterceptor: () => counter);
    full = QueryConstellationField(
      constellationFieldCase: ConstellationFieldCase(
        ConstellationFieldRepository(
          db,
          DriftUserProfileBatchLookup(db, UserAvailabilityRepository(db)),
        ),
        env: env,
        logger: logger,
      ),
    );
    targeted = QueryConstellationFieldRequests(
      case_: ConstellationFieldRequestsCase(
        ConstellationFieldRequestsRepository(db),
        env: env,
        logger: logger,
      ),
    );
    mute = MutationNotificationPreferences(
      useCase: NotificationPreferenceCase(NotificationPreferenceRepository(db)),
    );
    offers = _OfferCases.build(db, env, logger);
  });

  tearDownAll(() async {
    await tearDownDisposablePgWriter(session: session, drift: db);
  });

  Future<Result> sql(String statement, [Map<String, Object?>? parameters]) =>
      session.writer.execute(Sql.named(statement), parameters: parameters);

  Future<void> beacon(
    String id, {
    String by = _author,
    int status = _open,
    bool post = false,
  }) => sql(
    '''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, is_discoverable,
   published_at, expires_at)
VALUES (@id, @by, ${post ? "''" : "'Field item'"}, '', @status, @kind,
        ${!post}, now(), ${post ? "now() + interval '30 days'" : 'NULL'})
''',
    {'id': id, 'by': by, 'status': status, 'kind': post ? 1 : 0},
  );

  Future<void> forward(String id, {required String to, String by = _author}) =>
      sql(
        '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@id, @by, @to)
''',
        {'id': id, 'by': by, 'to': to},
      );

  /// An active offer nobody answered, made on the given [day].
  Future<void> offerRow(
    String by, {
    String on = _request,
    int day = 20,
    int kind = _ordinary,
  }) => sql(
    '''
INSERT INTO public.beacon_help_offer
  (beacon_id, user_id, status, offer_kind, created_at)
VALUES (@on, @by, 0, @kind, @at)
''',
    {'on': on, 'by': by, 'kind': kind, 'at': DateTime.utc(2030, 1, day)},
  );

  Future<void> participantRow(
    String user, {
    required int roomAccess,
    String on = _request,
    int role = BeaconParticipantRoleBits.helper,
  }) => sql(
    '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
VALUES (@on, @user, @role, 0, @access)
''',
    {'on': on, 'user': user, 'role': role, 'access': roomAccess},
  );

  Future<void> answerRow(
    String offerer, {
    required int responseType,
    String on = _request,
  }) => sql(
    '''
INSERT INTO public.beacon_help_offer_coordination
  (offer_beacon_id, offer_user_id, author_user_id, response_type)
VALUES (@on, @offerer, '$_author', @type)
''',
    {'on': on, 'offerer': offerer, 'type': responseType},
  );

  Future<void> block({required String by, required String who}) => sql(
    '''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@by, @who, @by)
''',
    {'by': by, 'who': who},
  );

  Future<void> setStatus(int status, {String id = _request}) => sql(
    'UPDATE public.beacon SET status = @status WHERE id = @id',
    {'id': id, 'status': status},
  );

  Future<int> offerStatus(String by) async =>
      (await sql(
            'SELECT status FROM public.beacon_help_offer '
            'WHERE beacon_id = @on AND user_id = @by',
            {'on': _request, 'by': by},
          )).single.single!
          as int;

  /// Offers made after «Enough help» are backups with a live obligation for
  /// the author; the Request is then put into [status].
  Future<void> backupOffer(String by, {required int status}) async {
    await setStatus(_enoughHelp);
    await offers.help.offerHelp(beaconId: _request, userId: by);
    final kind = await sql(
      'SELECT offer_kind FROM public.beacon_help_offer '
      'WHERE beacon_id = @on AND user_id = @by',
      {'on': _request, 'by': by},
    );
    expect(kind.single.single, _backup);
    final live = await sql(
      '''
SELECT count(*)::int
FROM public.notification_outbox outbox
JOIN public.attention_occurrence occ ON occ.id = outbox.occurrence_id
WHERE occ.event_type = 'helpOfferSubmitted' AND outbox.beacon_id = @on
  AND outbox.account_id = '$_author' AND outbox.target_entity_id = @by
  AND outbox.settlement_kind IS NULL
''',
      {'on': _request, 'by': by},
    );
    expect(live.single.single, 1);
    await setStatus(status);
  }

  setUp(() async {
    await session.writer.execute('''
TRUNCATE public.notification_outbox, public.attention_occurrence_recipient,
  public.attention_occurrence, public.beacon, public."user" CASCADE
''');
    for (final (index, id) in [
      _author,
      _reader,
      _ann,
      _bob,
      _cat,
      _dan,
    ].indexed) {
      await sql(
        '''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
''',
        {'id': id, 'key': pgTestPublicKey('field-offers', index + 1)},
      );
    }
    await beacon(_request);
  });

  Future<Map<String, dynamic>> field({
    String as = _author,
    bool showClosed = false,
    String projection = 'FULL',
  }) async =>
      await full.constellationField.resolve!(null, {
            kGlobalInputQueryJwt: JwtEntity(sub: as),
            'showClosed': showClosed,
            'participatedOnly': false,
            'projection': projection,
          })
          as Map<String, dynamic>;

  Map<String, dynamic> rowOf(Object? rows, String id) {
    final list = (rows! as List).cast<Map<String, dynamic>>();
    expect(list.map((row) => row['id']), contains(id));
    return list.singleWhere((row) => row['id'] == id);
  }

  Future<Map<String, dynamic>> fullRow({
    String as = _author,
    String id = _request,
    bool showClosed = false,
  }) async =>
      rowOf((await field(as: as, showClosed: showClosed))['requests'], id);

  Future<Map<String, dynamic>> byIdsRow({
    required String as,
    String id = _request,
  }) async => rowOf(
    await targeted.constellationFieldRequests.resolve!(null, {
      kGlobalInputQueryJwt: JwtEntity(sub: as),
      'ids': [id],
      'showClosed': false,
      'participatedOnly': false,
    }),
    id,
  );

  Future<void> pin(String id, {required String as}) =>
      constellationAnchorRepositoryFor(db).applyAnchorUpsert(
        viewerId: as,
        context: '',
        target: ConstellationAnchorTarget.beacon(id),
        position: const ConstellationAnchorPosition(
          xUnits: 1,
          yUnits: 2,
          coordinateSpaceVersion: 1,
        ),
      );

  Future<Map<String, dynamic>> pinnedRow({
    required String as,
    String id = _request,
    String projection = 'ANCHORS',
  }) async {
    final snapshot = await field(as: as, projection: projection);
    return rowOf((snapshot['anchorProjection'] as Map)['pinnedRequests'], id);
  }

  Future<void> expectPending(List<String> ids, {String? reason}) async =>
      expect(
        await fullRow(),
        containsPair(_pendingKey, ids),
        reason: reason,
      );

  Future<void> setMute(
    String id,
    DateTime? until, {
    required String as,
  }) async => expect(
    await mute.beaconMuteSet.resolve!(null, {
      kGlobalInputQueryJwt: JwtEntity(sub: as),
      'beaconId': id,
      'mutedUntil': until?.toUtc().toIso8601String(),
    }),
    isTrue,
  );

  group('An author sees who still waits for an answer', () {
    test(
      'unanswered offers are listed from the oldest to the newest',
      () async {
        // Row order and id order both disagree with the order of the offers.
        await offerRow(_ann, day: 3);
        await offerRow(_bob, day: 2);
        await offerRow(_cat, day: 1);
        await expectPending([_cat, _bob, _ann]);
      },
    );

    test(
      'offers made at the same moment are listed in user id order',
      () async {
        await offerRow(_cat);
        await offerRow(_ann);
        await offerRow(_bob);
        await expectPending([_ann, _bob, _cat]);
      },
    );

    test('an edited offer keeps its place in the queue', () async {
      await offerRow(_bob, day: 1);
      await offerRow(_ann, day: 2);
      await offers.help.offerHelp(
        beaconId: _request,
        userId: _bob,
        message: 'I can also bring tools',
      );
      await expectPending([_bob, _ann]);
    });

    test('an offer made again after a withdrawal keeps its place', () async {
      await offerRow(_bob, day: 1);
      await offerRow(_ann, day: 2);
      await offers.help.withdraw(
        beaconId: _request,
        userId: _bob,
        withdrawReason: 'timing',
      );
      await offers.help.offerHelp(beaconId: _request, userId: _bob);
      expect(await offerStatus(_bob), 0);
      await expectPending([_bob, _ann]);
    });

    test('a Request without offers has nobody waiting', () async {
      await expectPending([]);
    });

    for (final status in [_open, _needsMoreHelp, _enoughHelp]) {
      test(
        'an ordinary offer waits while the Request status is $status',
        () async {
          await offerRow(_ann);
          await setStatus(status);
          await expectPending([_ann]);
        },
      );
    }

    for (final status in [_wrappingUp, _closed]) {
      test(
        'nobody waits once the Request has left the open statuses ($status)',
        () async {
          await offerRow(_ann);
          await setStatus(status);
          final row = await fullRow(showClosed: true);
          expect(row['status'], status);
          expect(row['helpOfferCount'], 1);
          expect(row, containsPair(_pendingKey, isEmpty));
        },
      );
    }

    test('each Request lists only its own offerers', () async {
      await beacon(_otherRequest);
      await offerRow(_ann);
      await offerRow(_bob, on: _otherRequest);
      final rows = (await field())['requests'];
      expect(rowOf(rows, _request), containsPair(_pendingKey, [_ann]));
      expect(rowOf(rows, _otherRequest), containsPair(_pendingKey, [_bob]));
    });
  });

  group('An offer that needs no answer is not waiting', () {
    // Everyone else offered before this person, who always waits.
    setUp(() => offerRow(_dan, day: 28));

    test('an accepted offerer is absent', () async {
      await offers.help.offerHelp(beaconId: _request, userId: _ann);
      await offers.coordination.acceptHelpOffer(
        beaconId: _request,
        offerUserId: _ann,
        actorUserId: _author,
      );
      expect(await offerStatus(_ann), 0);
      await expectPending([_dan]);
    });

    test(
      'an offerer admitted to the room without an answer is absent',
      () async {
        await offerRow(_ann);
        await participantRow(_ann, roomAccess: 3);
        await expectPending([_dan]);
      },
    );

    for (final responseType in [0, 1, 2, 3, 4]) {
      test(
        'an offerer answered with response $responseType but not admitted is absent',
        () async {
          await offerRow(_ann);
          await answerRow(_ann, responseType: responseType);
          await expectPending([_dan]);
        },
      );
    }

    test('a declined offerer is absent', () async {
      await offers.help.offerHelp(beaconId: _request, userId: _ann);
      await offers.coordination.declineHelpOffer(
        beaconId: _request,
        offerUserId: _ann,
        actorUserId: _author,
        reason: 'Someone else is closer',
      );
      expect(await offerStatus(_ann), 1);
      await expectPending([_dan]);
    });

    test('a withdrawn offerer is absent', () async {
      await offers.help.offerHelp(beaconId: _request, userId: _ann);
      await offers.help.withdraw(
        beaconId: _request,
        userId: _ann,
        withdrawReason: 'timing',
      );
      expect(await offerStatus(_ann), 1);
      await expectPending([_dan]);
    });

    test('an offerer the author blocked is absent', () async {
      await offerRow(_ann);
      await block(by: _author, who: _ann);
      await expectPending([_dan]);
    });

    test('an offerer who blocked the author is absent', () async {
      await offerRow(_ann);
      await block(by: _ann, who: _author);
      await expectPending([_dan]);
    });

    test(
      'the offer count still includes admitted and blocked offerers',
      () async {
        await offerRow(_ann);
        await participantRow(_ann, roomAccess: 3);
        await offerRow(_bob);
        await block(by: _author, who: _bob);
        await offerRow(_cat);
        await block(by: _cat, who: _author);
        final row = await fullRow();
        expect(row['helpOfferCount'], 4);
        expect(row, containsPair(_pendingKey, [_dan]));
      },
    );

    test('a participant not admitted to the room still waits', () async {
      await offerRow(_ann);
      await participantRow(_ann, roomAccess: 0);
      await expectPending([_ann, _dan]);
    });

    test(
      'an answer or admission on another Request leaves the offer waiting',
      () async {
        await beacon(_otherRequest);
        await offerRow(_ann);
        await offerRow(_ann, on: _otherRequest);
        await answerRow(_ann, on: _otherRequest, responseType: 0);
        await participantRow(_ann, on: _otherRequest, roomAccess: 3);
        await expectPending([_ann, _dan]);
      },
    );
  });

  group('A backup offer waits only while the author can still need it', () {
    setUp(() => offerRow(_dan, day: 1));

    for (final status in [_open, _needsMoreHelp]) {
      test(
        'at status $status it waits until the author keeps it as standby',
        () async {
          await backupOffer(_ann, status: status);
          // The backup was offered now; the ordinary offer is dated in 2030.
          await expectPending([_ann, _dan]);

          await offers.coordination.keepHelpOfferAsStandby(
            beaconId: _request,
            offerUserId: _ann,
            actorUserId: _author,
          );
          expect(await offerStatus(_ann), 0);
          await expectPending([_dan]);
        },
      );
    }

    test('it does not wait when the Request has enough help', () async {
      await backupOffer(_ann, status: _enoughHelp);
      await expectPending([_dan]);
    });

    test(
      'an unsettled backup on another Request does not make it wait here',
      () async {
        await backupOffer(_ann, status: _open);
        await beacon(_otherRequest);
        await offerRow(_ann, on: _otherRequest, kind: _backup);
        final rows = (await field())['requests'];
        expect(rowOf(rows, _otherRequest), containsPair(_pendingKey, isEmpty));
        expect(rowOf(rows, _request), containsPair(_pendingKey, [_ann, _dan]));
      },
    );
  });

  group('Field admitted helpers', () {
    Map<String, dynamic> preview(List<String> users) => {
      'total': users.length,
      'people': [
        for (final id in users.take(3))
          {'id': id, 'displayName': id, 'avatarImageId': null},
      ],
    };

    test(
      'a forwarded non-member sees only their visible helpers before ranking and counting',
      () async {
        await forward(_request, to: _reader);
        for (final id in [_ann, _bob, _cat, _dan]) {
          await participantRow(id, roomAccess: 3);
        }
        await block(by: _reader, who: _ann);
        await block(by: _bob, who: _reader);
        expect(
          (await fullRow())['admittedHelpers'],
          preview([_ann, _bob, _cat, _dan]),
        );
        expect(
          (await fullRow(as: _reader))['admittedHelpers'],
          preview([_cat, _dan]),
        );
        await block(by: _author, who: _reader);
        expect((await field(as: _reader))['requests'], isEmpty);
      },
    );

    test(
      'no hidden name, author-blocked helper or applicant leaks into the total',
      () async {
        await participantRow(_ann, roomAccess: 3);
        await participantRow(_bob, roomAccess: 3);
        await block(by: _author, who: _ann);
        await sql(
          'UPDATE public."user" SET display_name = @name WHERE id = @id',
          {'id': _bob, 'name': '   '},
        );
        await offerRow(_cat);
        await participantRow(_dan, roomAccess: 1);
        expect(await fullRow(), containsPair('admittedHelpers', isNull));
      },
    );
  });

  group('Only the author learns who is waiting', () {
    for (final (name, viewer) in [
      ('the offerer', _ann),
      ('another reader', _reader),
      ('an admitted steward', _bob),
    ]) {
      test('$name gets an empty list in the full and by-ids reads', () async {
        await offerRow(_ann);
        await forward(_request, to: viewer);
        if (viewer == _bob) {
          await participantRow(
            _bob,
            roomAccess: 3,
            role: BeaconParticipantRoleBits.steward,
          );
          // The Field shows an admitted viewer the Requests of visible people.
          await sql(
            'INSERT INTO public.vote_user (subject, object, amount) '
            'VALUES (@a, @b, 1), (@b, @a, 1)',
            {'a': viewer, 'b': _author},
          );
        }
        for (final row in [
          await fullRow(as: viewer),
          await byIdsRow(as: viewer),
        ]) {
          expect(row['helpOfferCount'], 1);
          expect(row, containsPair(_pendingKey, isEmpty));
        }
        await expectPending([_ann], reason: 'the author still sees the offer');
      });
    }
  });

  group('Pinned Requests carry the same offer signal', () {
    test(
      'a pinned own Request lists the same people as the full read',
      () async {
        await offerRow(_ann, day: 2);
        await offerRow(_bob, day: 1);
        final unpinned = await fullRow();
        expect(unpinned, containsPair(_pendingKey, [_bob, _ann]));
        await pin(_request, as: _author);
        expect(
          await pinnedRow(as: _author),
          containsPair(_pendingKey, unpinned[_pendingKey]),
        );
        expect(
          await pinnedRow(as: _author, projection: 'FULL'),
          containsPair(_pendingKey, unpinned[_pendingKey]),
        );
      },
    );

    test('a pinned closed own Request has nobody waiting', () async {
      await offerRow(_ann);
      await pin(_request, as: _author);
      await setStatus(_closed);
      final row = await pinnedRow(as: _author);
      expect(row['pinState'], 'closed');
      expect(row, containsPair(_pendingKey, isEmpty));
    });

    test(
      'a placeholder pin shows no offers and no mute even when muted',
      () async {
        await forward(_request, to: _reader);
        await offerRow(_ann);
        await pin(_request, as: _reader);
        await setMute(_request, null, as: _reader);
        await block(by: _reader, who: _author);
        final row = await pinnedRow(as: _reader);
        expect(row['pinState'], 'blockedByMe');
        expect(row, containsPair(_pendingKey, isEmpty));
        expect(row, containsPair(_mutedKey, false));
      },
    );
  });

  group('The Field tells the viewer which items they muted', () {
    final now = DateTime.timestamp();
    // `null` in [mutes] is an indefinite mute; no entry is no mute at all.
    for (final (name, mutes, muted) in <(String, List<DateTime?>, bool)>[
      ('an indefinite mute', [null], true),
      ('a mute that ends tomorrow', [now.add(const Duration(days: 1))], true),
      (
        'a mute that ended yesterday',
        [now.subtract(const Duration(days: 1))],
        false,
      ),
      ('no mute', [], false),
    ]) {
      test(
        '$name makes a Request ${muted ? 'muted and quiet' : 'neither muted nor quiet'}',
        () async {
          await forward(_request, to: _reader);
          for (final until in mutes) {
            await setMute(_request, until, as: _reader);
          }
          for (final row in [
            await fullRow(as: _reader),
            await byIdsRow(as: _reader),
          ]) {
            expect(row, containsPair(_mutedKey, muted));
            // Never opened by the viewer, so only a mute can keep it read.
            expect(row, containsPair('has_unread', !muted));
          }
        },
      );
    }

    test(
      'a mute set by another account does not mute it for the viewer',
      () async {
        await forward(_request, to: _reader);
        await setMute(_request, null, as: _author);
        expect(await fullRow(as: _reader), containsPair(_mutedKey, false));
        expect(await byIdsRow(as: _reader), containsPair(_mutedKey, false));
        expect(await fullRow(), containsPair(_mutedKey, true));
      },
    );

    test('muting one Request leaves the others unmuted', () async {
      await beacon(_otherRequest);
      await setMute(_otherRequest, null, as: _author);
      final rows = (await field())['requests'];
      expect(rowOf(rows, _request), containsPair(_mutedKey, false));
      expect(rowOf(rows, _otherRequest), containsPair(_mutedKey, true));
    });

    test('a muted pinned Post is muted and has nobody waiting', () async {
      await beacon(_post, post: true);
      await forward(_post, to: _reader);
      await pin(_post, as: _reader);
      await setMute(_post, null, as: _reader);
      final row = await pinnedRow(as: _reader, id: _post);
      expect(row['kind'], 1);
      expect(row, containsPair(_mutedKey, true));
      expect(row, containsPair('has_unread', false));
      expect(row, containsPair(_pendingKey, isEmpty));
    });
  });

  test(
    'reading waiting offers takes as many statements for 13 own Requests as for one',
    () async {
      Future<void> twoOffers(String id) async {
        await participantRow(_cat, on: id, roomAccess: 3);
        await offerRow(_bob, on: id, day: 1);
        await offerRow(_ann, on: id, day: 2);
      }

      Future<(int, List<Map<String, dynamic>>)> measured() async {
        // Fills person_visible_set_cache and the first-seen rows, whose writes
        // would otherwise count towards the first read only.
        await field();
        counter.reset();
        final rows = ((await field())['requests'] as List)
            .cast<Map<String, dynamic>>();
        return (counter.count, rows);
      }

      await twoOffers(_request);
      final (one, oneRow) = await measured();
      for (var i = 0; i < 12; i++) {
        await beacon('BfieldoffersX$i');
        await twoOffers('BfieldoffersX$i');
      }
      final (many, manyRows) = await measured();

      expect(oneRow, hasLength(1));
      expect(manyRows, hasLength(13));
      expect(many, one);
      for (final row in [...oneRow, ...manyRows]) {
        expect(row, containsPair(_pendingKey, [_bob, _ann]));
        expect(row['admittedHelpers'], containsPair('total', 1));
      }
    },
  );
}

/// The real offer and coordination use cases over the test database.
final class _OfferCases {
  const _OfferCases({required this.help, required this.coordination});

  factory _OfferCases.build(TenturaDb db, Env env, Logger logger) {
    final attention = TransactionalAttentionCase(
      MutatingUnitOfWork(db),
      AttentionDispatchRepository(db, logger),
    );
    final settlement = AttentionSystemSettlementRepository(db);
    final room = BeaconRoomRepository(db);
    final helpOffers = HelpOfferRepository(db);
    final commitments = CommitmentRepository(db);
    final beacons = BeaconRepository(db);
    final intents = AttentionIntentCase(
      BeaconRoomNotificationContextRepository(
        room,
        db,
        helpOffers,
        commitments,
      ),
      UserRepository(
        env,
        db,
        _NoopInviteGenealogyRepository(),
        InviteSeedPromptRepositoryMock(),
      ),
      BeaconAccessRepository(db),
      FakeUserBlockRepository(),
    );
    return _OfferCases(
      help: HelpOfferCase(
        helpOffers,
        beacons,
        commitments,
        InboxRepository(db),
        CapabilityCase(
          PersonCapabilityEventRepository(db),
          env: env,
          logger: logger,
        ),
        FakeBeaconAccessGuard(),
        roomRepository: room,
        attentionIntents: intents,
        attention: attention,
        attentionSystemSettlement: settlement,
        env: env,
        logger: logger,
      ),
      coordination: CoordinationCase(
        beacons,
        helpOffers,
        CoordinationRepository(
          db,
          DriftUserProfileBatchLookup(db, UserAvailabilityRepository(db)),
          VoteUserFriendshipLookup(db),
          room,
        ),
        room,
        FakeUserBlockRepository(),
        commitments,
        CommitmentQueryCase(commitments, helpOffers, env: env, logger: logger),
        BeaconHierarchyRepository(db),
        attentionIntents: intents,
        attention: attention,
        attentionSystemSettlement: settlement,
        guard: FakeBeaconAccessGuard(),
        env: env,
        logger: logger,
      ),
    );
  }

  final HelpOfferCase help;
  final CoordinationCase coordination;
}

final class _NoopInviteGenealogyRepository extends Fake
    implements InviteGenealogyRepositoryPort {}
