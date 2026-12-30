@Tags(['pg'])
library;

import 'package:test/test.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/domain/port/dashboard_read_storage_port.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/closure_finalize_sweep_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';

import '../../support/dashboard_event_source_pg_fixture.dart';
import '../../support/field_events_pg_fixture.dart';

Future<void> main() async {
  final f = FieldEventsPgFixture();
  if (!await f.register('transitions')) return;
  var serial = 0;
  late String id;
  setUp(() => id = 'Bfetrans${++serial}');

  Future<void> switchTo(
    BeaconStatus status, {
    String actor = fieldAuthor,
  }) async {
    await getIt<CoordinationCase>().setBeaconStatus(
      beaconId: id,
      authorUserId: actor,
      status: status.smallintValue,
    );
  }

  Future<void> close() =>
      getIt<ClosureCase>().close(authorId: fieldAuthor, beaconId: id);

  Future<void> admit(String helper) async {
    await f.forward(id, fieldAuthor, helper);
    await getIt<HelpOfferCase>().offerHelp(beaconId: id, userId: helper);
    await getIt<CoordinationCase>().acceptHelpOffer(
      beaconId: id,
      offerUserId: helper,
      actorUserId: fieldAuthor,
    );
  }

  Future<void> checkStatus(BeaconStatus status) async {
    final row = await f.db.execute(
      "SELECT status FROM public.beacon WHERE id = '$id'",
    );
    expect(row.single.single, status.smallintValue);
  }

  Future<void> openReview() async {
    await f.beacon(id, forwarded: true);
    for (final helper in fieldHelpers) {
      await admit(helper);
    }
    await close();
    await checkStatus(BeaconStatus.reviewOpen);
  }

  Future<DateTime> logged(
    BeaconStatus from,
    BeaconStatus to, {
    String? actor = fieldAuthor,
  }) async {
    final rows = await f.db.execute('''
SELECT actor_id, created_at FROM public.beacon_activity_event
WHERE beacon_id = '$id' AND type = ${BeaconActivityEventTypeBits.beaconLifecycleChanged}
 AND diff->>'fromStatus' = '${from.smallintValue}' AND diff->>'toStatus' = '${to.smallintValue}'
''');
    expect(rows.single[0], actor);
    return (rows.single[1]! as DateTime).toUtc();
  }

  Future<FieldEventJson> onlyEvent(
    String type,
    DateTime at, {
    String title = fieldTitle,
    FieldEventJson? snapshot,
  }) async {
    expect(await f.readable(id), isTrue);
    final page = snapshot == null ? await f.read() : f.decode(snapshot);
    expect(page.capped, isFalse);
    expect(page.events, hasLength(1));
    final event = page.events.single;
    expect(event['type'], type);
    expect(event['beaconId'], id);
    expect(eventTime(event), at);
    expect(event['title'], title);
    expect(event['authorId'], fieldAuthor);
    expect(event['authorName'], 'Анна');
    expect(event['authorImage'], fieldAvatar);
    return event;
  }

  for (final automatic in [false, true]) {
    test(
      'Dashboard ${automatic ? 'actorless finalization' : 'direct close'} '
      'leaves one author-attributed closure until it is marked read',
      () async {
        final from = automatic ? BeaconStatus.reviewOpen : BeaconStatus.open;
        if (automatic) {
          await openReview();
          expect(await readDashboard(), isEmpty);
          await f.db.execute('''
UPDATE public.beacon_closure SET opened_at = now() - interval '8 days',
  closes_at = now() - interval '1 hour' WHERE beacon_id = '$id'
''');
          await getIt<ClosureFinalizeSweepCase>().runDue();
        } else {
          await f.beacon(id, forwarded: true, publicationTime: 'now()');
          expect((await readDashboard()).map((e) => e.key), ['$id:newRequest']);
          await close();
        }
        await checkStatus(BeaconStatus.closed);
        final at = await logged(
          from,
          BeaconStatus.closed,
          actor: automatic ? null : fieldAuthor,
        );
        final legacy = await onlyEvent('closure', at);
        final events = await readDashboard();
        expect(events, hasLength(1));
        final event = events.single;
        expect(event.beaconId, id);
        expect(event.type.name, 'closure');
        expect(event.occurredAt.toUtc(), at);
        expect(event.key, transitionKey(id, 'closure', at));
        expect(event.key, legacy['key']);
        expect(event.title, fieldTitle);
        expect(event.authorId, fieldAuthor);
        expect(event.authorName, 'Анна');
        expect(event.authorImage?.id, fieldAvatar['id']);
        await markDashboardRead(
          DashboardEventIdentity.transition(
            id,
            ConstellationFieldEventType.closure,
            at,
          ),
        );
        expect(await readDashboard(), isEmpty);
        expect(await readDashboard(), isEmpty);
      },
    );
  }

  for (final from in [
    BeaconStatus.open,
    BeaconStatus.needsMoreHelp,
    BeaconStatus.enoughHelp,
  ]) {
    test(
      'direct close from ${from.name} gives one closure at the logged time',
      () async {
        await f.beacon(id, status: from.smallintValue, forwarded: true);
        await close();
        await onlyEvent('closure', await logged(from, BeaconStatus.closed));
      },
    );
  }

  for (final expiry in [false, true]) {
    test(
      '${expiry ? 'Automatic expiry' : 'Author finishing Final check early'} gives one closure attributed to the author',
      () async {
        await openReview();
        if (expiry) {
          await f.db.execute('''
UPDATE public.beacon_closure SET opened_at = now() - interval '8 days',
  closes_at = now() - interval '1 hour' WHERE beacon_id = '$id'
''');
          await getIt<ClosureFinalizeSweepCase>().runDue();
        } else {
          // After the 48-hour voting grace but before the review deadline.
          await f.db.execute(
            "UPDATE public.beacon_closure SET opened_at = now() - interval '3 days' WHERE beacon_id = '$id'",
          );
          for (final helper in fieldHelpers) {
            await f.db.execute('''
INSERT INTO public.beacon_closure_outcome (beacon_id, helper_id, outcome)
VALUES ('$id', '$helper', 1)
''');
          }
          await getIt<ClosureCase>().closeNow(
            authorId: fieldAuthor,
            beaconId: id,
          );
        }
        await checkStatus(BeaconStatus.closed);
        final at = await logged(
          BeaconStatus.reviewOpen,
          BeaconStatus.closed,
          actor: expiry ? null : fieldAuthor,
        );
        await onlyEvent('closure', at);
      },
    );
  }

  for (final from in [BeaconStatus.open, BeaconStatus.needsMoreHelp]) {
    test(
      'switching ${from.name} to enough help gives one event at the logged time',
      () async {
        await f.beacon(id, status: from.smallintValue);
        await switchTo(BeaconStatus.enoughHelp);
        await onlyEvent(
          'enoughHelp',
          await logged(from, BeaconStatus.enoughHelp),
        );
      },
    );
  }

  test(
    'a steward switching to enough help does not replace the author',
    () async {
      await f.beacon(id);
      await f.db.execute(
        "INSERT INTO public.beacon_steward (beacon_id, user_id) VALUES ('$id', '$fieldOther')",
      );
      await switchTo(BeaconStatus.enoughHelp, actor: fieldOther);
      await onlyEvent(
        'enoughHelp',
        await logged(
          BeaconStatus.open,
          BeaconStatus.enoughHelp,
          actor: fieldOther,
        ),
      );
    },
  );

  for (final field in ['title', 'description', 'schedule']) {
    test(
      'editing the $field keeps the original enough-help key and time and shows the current title',
      () async {
        await f.beacon(id);
        await switchTo(BeaconStatus.enoughHelp);
        final at = await logged(BeaconStatus.open, BeaconStatus.enoughHelp);
        final snapshot = await f.post(f.jwt);
        final title = field == 'title' ? 'Поставить теплицу' : fieldTitle;
        final description = field == 'description' ? 'New location' : 'Garden';
        final endAt = field == 'schedule'
            ? DateTime.timestamp().add(const Duration(days: 3))
            : null;
        final edited = await getIt<BeaconCase>().update(
          userId: fieldAuthor,
          beaconId: id,
          title: title,
          description: description,
          endAt: endAt,
        );
        expect(edited.title, title);
        expect(edited.description, description);
        if (endAt != null) expect(edited.endAt, isNotNull);
        final before = await onlyEvent('enoughHelp', at, snapshot: snapshot);
        final after = await onlyEvent('enoughHelp', at, title: title);
        expect(after['key'], before['key']);
      },
    );
  }

  group('Only Request closure and enough help add Field events', () {
    // An unrelated transition must remain visible even in all negative cases.
    const control = 'Bfecontrol01';
    setUp(() async {
      await f.beacon(control, status: 8);
      await f.log(control);
    });
    Future<void> onlyControl() async {
      final page = await f.read();
      expect(page.events.map((e) => e['beaconId']), [control]);
      expect(page.capped, isFalse);
    }

    test(
      'publishing a discoverable Request is not a transition event',
      () async {
        final item = await getIt<BeaconCase>().create(
          userId: fieldAuthor,
          title: fieldTitle,
          description: 'Garden',
          isDiscoverable: true,
        );
        expect(item.status, BeaconStatus.open);
        expect(await f.readable(item.id), isTrue);
        await onlyControl();
      },
    );

    for (final status in [BeaconStatus.needsMoreHelp, BeaconStatus.open]) {
      test('moving to ${status.name} adds nothing', () async {
        await f.beacon(id, status: status == BeaconStatus.open ? 7 : 0);
        await switchTo(status);
        await checkStatus(status);
        await onlyControl();
      });
    }

    for (final action in ['entering', 'extending', 'reopening from']) {
      test('$action Final check adds nothing', () async {
        await openReview();
        if (action == 'extending') {
          await getIt<ClosureCase>().extend(
            authorId: fieldAuthor,
            beaconId: id,
          );
        } else if (action == 'reopening from') {
          await getIt<ClosureCase>().reopen(
            authorId: fieldAuthor,
            beaconId: id,
          );
          await checkStatus(BeaconStatus.open);
        }
        await onlyControl();
      });
    }

    test('cancellation is not closure', () async {
      await f.beacon(id, forwarded: true);
      await getIt<BeaconCase>().beaconCancel(beaconId: id, userId: fieldAuthor);
      await checkStatus(BeaconStatus.cancelled);
      await onlyControl();
    });

    for (final leaves in [false, true]) {
      test('a helper ${leaves ? 'leaving' : 'joining'} adds nothing', () async {
        await f.beacon(id);
        await admit(fieldHelpers.first);
        if (leaves) {
          await getIt<HelpOfferCase>().withdraw(
            beaconId: id,
            userId: fieldHelpers.first,
            withdrawReason: 'timing',
          );
        }
        await onlyControl();
      });
    }

    test('closing a readable pinned Post is not a Request closure', () async {
      await f.db.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status, kind, is_discoverable, published_at, expires_at)
VALUES ('$id', '$fieldAuthor', '', '', 0, 1, false, now(), now() + interval '1 day')
''');
      await f.forward(id, fieldAuthor, fieldViewer);
      await f.pin(id);
      await getIt<PostCase>().close(userId: fieldAuthor, beaconId: id);
      await checkStatus(BeaconStatus.closed);
      expect(await f.readable(id), isTrue);
      await onlyControl();
    });

    test('deleting a closed Request removes its transition history', () async {
      await f.beacon(id, forwarded: true);
      await switchTo(BeaconStatus.enoughHelp);
      await close();
      await checkStatus(BeaconStatus.closed);
      await getIt<BeaconCase>().deleteById(beaconId: id, userId: fieldAuthor);
      await checkStatus(BeaconStatus.deleted);
      await onlyControl();
    });
  });
}
