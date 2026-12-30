@Tags(['pg'])
library;

import 'dart:io';

// The server VM supports mirrors; the Flutter workspace analyzer hides them.
// ignore: uri_does_not_exist
import 'dart:mirrors' as vm;

import 'package:test/test.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/data/repository/field_population_sql.dart';
import 'package:tentura_server/domain/port/dashboard_read_storage_port.dart';
import 'package:tentura_server/domain/request_context.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/dashboard_event_source_pg_fixture.dart';
import '../../support/field_events_pg_fixture.dart';

typedef _Admission = (String, DateTime);
typedef _Friend = (String, _Admission, int);
typedef _Page = ({List<_Admission> requests, Object? nextCursor});

// Temporary VM binding, like dashboard_event_source_pg_fixture.dart. Replace
// with typed calls when the port exists. Discover the pair by shape, not by
// prescribing names: a collection for the actor, and a page taking the same
// scope plus a person, a page size and an opaque continuation.
bool _returnsRows(vm.MethodMirror method, {bool page = false}) {
  final result = method.returnType.typeArguments.single;
  if (result.simpleName == #Record) return true;
  final iterable = vm.reflectType(Iterable<Object?>);
  if (result.isSubtypeOf(iterable)) return !page;
  return result is vm.ClassMirror &&
      result.instanceMembers.values.any(
        (vm.MethodMirror m) => m.isGetter && m.returnType.isSubtypeOf(iterable),
      );
}

String _name(vm.DeclarationMirror member) =>
    vm.MirrorSystem.getName(member.simpleName).toLowerCase();

bool _context(vm.ParameterMirror p) =>
    p.type.simpleName == #RequestContext ||
    (p.type.simpleName == #String && _name(p).contains('context'));

typedef _Inputs = ({Symbol person, Symbol size, Symbol continuation});

// A continuation is the remaining argument, not necessarily a String. Keep
// records and domain cursor objects opaque. Only use argument labels to
// distinguish duplicate types or extra optional parameters.
_Inputs? _pageInputs(vm.MethodMirror page, Set<Symbol> scope) {
  final args = <Symbol, Symbol>{
    for (final p in page.parameters)
      if (!_context(p) && !scope.contains(p.simpleName))
        p.simpleName: p.type.simpleName,
  };
  bool continuation(Symbol key) => RegExp(
    'cursor|after|token|continuation',
    caseSensitive: false,
  ).hasMatch(vm.MirrorSystem.getName(key));
  Symbol? take(Symbol type) {
    final keys = args.keys.where((key) => args[key] == type);
    if (keys.isEmpty) return null;
    final key = keys.firstWhere(
      (k) => !continuation(k),
      orElse: () => keys.first,
    );
    args.remove(key);
    return key;
  }

  final person = take(#String);
  final size = take(#int);
  if (person == null || size == null || args.isEmpty) return null;
  final cursors = args.length == 1 ? args.keys : args.keys.where(continuation);
  if (cursors.length != 1) return null;
  return (person: person, size: size, continuation: cursors.single);
}

({Type port, vm.MethodMirror groups, vm.MethodMirror page, _Inputs inputs})
_binding() {
  for (final lib in vm.currentMirrorSystem().libraries.values) {
    if (!lib.uri.toString().startsWith('package:tentura_server/domain/port/')) {
      continue;
    }
    for (final port in lib.declarations.values.whereType<vm.ClassMirror>()) {
      if (port.isPrivate ||
          port.typeVariables.isNotEmpty ||
          !getIt.isRegistered<Object>(type: port.reflectedType)) {
        continue;
      }
      final methods = port.declarations.values
          .whereType<vm.MethodMirror>()
          .where(
            (vm.MethodMirror m) =>
                !m.isPrivate &&
                !m.isStatic &&
                m.isRegularMethod &&
                m.returnType.simpleName == #Future,
          );
      for (final groups in methods) {
        final scope = <Symbol>{
          for (final p in groups.parameters)
            if (!_context(p) && !p.hasDefaultValue) p.simpleName,
        };
        if (scope.length > 1 || !_returnsRows(groups)) continue;
        for (final page in methods) {
          if (page == groups) continue;
          final inputs = _pageInputs(page, scope);
          if (inputs != null && _returnsRows(page, page: true)) {
            return (
              port: port.reflectedType,
              groups: groups,
              page: page,
              inputs: inputs,
            );
          }
        }
      }
    }
  }
  fail(
    'No server domain port registered for the Dashboard friends and per-person participation reads.',
  );
}

Future<Object> _read(
  String viewer, {
  String? person,
  int? limit,
  Object? cursor,
}) async {
  final context = RequestContext(requestId: 'friends')..actor = viewer;
  try {
    return await context.run(() async {
      final binding = _binding();
      final method = person == null ? binding.groups : binding.page;
      final arguments = <Symbol, Object?>{
        for (final p in binding.groups.parameters)
          if (!_context(p) && !p.hasDefaultValue) p.simpleName: viewer,
        if (person != null) ...{
          binding.inputs.person: person,
          binding.inputs.size: limit,
          binding.inputs.continuation: cursor,
        },
      };
      final positional = <Object?>[];
      final named = <Symbol, Object?>{};
      for (final p in method.parameters) {
        final Object? argument;
        if (arguments.containsKey(p.simpleName)) {
          argument = arguments[p.simpleName];
        } else if (_context(p)) {
          argument = p.type.simpleName == #RequestContext
              ? context
              : kConstellationContext;
        } else {
          continue; // Leave unrelated optional arguments at the port's defaults.
        }
        if (p.isNamed) {
          named[p.simpleName] = argument;
        } else {
          positional.add(argument);
        }
      }
      final port = getIt.get<Object>(type: binding.port);
      return vm
              .reflect(port)
              .invoke(method.simpleName, positional, named)
              .reflectee
          as Future<Object>;
    });
  } finally {
    context.dispose();
  }
}

// Read the actual projected values, never deriving counts, timestamps,
// representatives or the continuation from the fixture or the other read.
Map<String, Object?> _fields(Object row, {Type? declared}) {
  final mirror = vm.reflect(row);
  if (row is Record) {
    // Record getters aren't enumerated by instanceMembers. The VM exposes
    // their labels on the record type; only read getters on this outer row.
    final signature = row.runtimeType.toString();
    var outer = signature.substring(1, signature.length - 1);
    final inner = RegExp(r'\([^()]*\)|<[^<>]*>');
    while (inner.hasMatch(outer)) {
      outer = outer.replaceAll(inner, '_');
    }
    final fields = <String, Object?>{};
    for (final part in outer.replaceAll(RegExp('[{}]'), '').split(', ')) {
      final label = part.contains(' ')
          ? part.split(' ').last
          : '\$${fields.length + 1}';
      fields[label.toLowerCase()] = mirror.getField(Symbol(label)).reflectee;
    }
    return fields;
  }
  return {
    for (final m in mirror.type.instanceMembers.values)
      if (m.isGetter &&
          !m.isPrivate &&
          m.simpleName != #hashCode &&
          m.simpleName != #runtimeType &&
          (declared == null ||
              m.returnType.isSubtypeOf(vm.reflectType(declared))))
        _name(m): mirror.getField(m.simpleName).reflectee,
  };
}

// DTO getters expose their declared types. Dart records expose only the
// instantiated field types. Neither timestamps nor counts have prescribed names.
T _scalar<T>(Object row) =>
    _fields(row, declared: T).values.whereType<T>().single;

// Only disambiguate competing IDs or nested objects by role.
T _value<T>(Map<String, Object?> fields, String role) {
  final candidates = fields.entries.where((e) => e.value is T);
  if (candidates.length == 1) return candidates.single.value as T;
  final matches = candidates.where((e) => RegExp(role).hasMatch(e.key));
  return matches.single.value as T;
}

_Admission _row(Object row) {
  final fields = _fields(row);
  return (
    _value<String>(fields, r'(request|beacon).*id$|^id$'),
    _scalar<DateTime>(row).toUtc(),
  );
}

_Friend _friend(Object row) {
  final fields = _fields(row);
  final nested = {
    for (final e in fields.entries)
      if (e.value case final Object value
          when value is! String &&
              value is! num &&
              value is! bool &&
              value is! DateTime)
        e.key: value,
  };
  final representative = fields.values.whereType<DateTime>().isNotEmpty
      ? row
      : _value<Object>(nested, 'representative|latest|first|request|beacon');
  return (
    _value<String>(fields, r'^(person|friend|helper|user|peer).*id$|^id$'),
    _row(representative),
    _scalar<int>(row),
  );
}

Iterable<Object> _rows(Object result) => result is Iterable<Object>
    ? result
    : _fields(result).values.whereType<Iterable<Object>>().single;

Future<List<_Friend>> _friends([String viewer = fieldViewer]) async =>
    _rows(await _read(viewer)).map(_friend).toList();

Future<_Page> _requests(
  String person, {
  String viewer = fieldViewer,
  int limit = 10,
  Object? cursor,
}) async {
  final page = await _read(
    viewer,
    person: person,
    limit: limit,
    cursor: cursor,
  );
  final fields = _fields(page)..removeWhere((_, v) => v is Iterable<Object>);
  return (
    requests: _rows(page).map(_row).toList(),
    nextCursor: _value<Object?>(fields, 'cursor|next|after|token|continuation'),
  );
}

/// The map and each list are in the exact expected order. Check both surfaces
/// including direct requests for people who are missing from the first read.
Future<void> _expectProjection(
  Map<String, List<_Admission>> expected, {
  String viewer = fieldViewer,
  List<String> denied = const [],
}) async {
  expect(await _friends(viewer), [
    for (final e in expected.entries)
      (e.key, e.value.first, e.value.length - 1),
  ], reason: 'friends, representatives and additional counts for $viewer');
  for (final person in [...expected.keys, ...denied]) {
    final page = await _requests(person, viewer: viewer);
    expect(
      page.requests,
      expected[person] ?? <_Admission>[],
      reason: '$viewer viewing $person',
    );
    expect(page.nextCursor, isNull, reason: 'end of list for $person');
  }
}

const _a = 'Bfriends00001';
const _b = 'Bfriends00002';
const _c = 'Bfriends00003';
const _d = 'Bfriends00004';
const _four = [_a, _b, _c, _d];
final _day = DateTime.timestamp().subtract(const Duration(days: 1));
DateTime _time(int tick) =>
    DateTime.utc(_day.year, _day.month, _day.day, 12, 0, 0, 123, tick);

Future<void> main() async {
  final f = FieldEventsPgFixture();
  if (!await f.register('friends')) return;
  final [ann, bob, cat] = fieldHelpers;

  Future<void> sql(String statement) => f.db.execute(statement);

  // register('friends') owns a disposable database, including this stub.
  // Substitute only the MeritRank population, not bonds, forward presence,
  // the admitted-helper view or any content/Field policy.
  setUpAll(() async {
    await sql(
      'CREATE TABLE public.test_visible (viewer text, peer text, PRIMARY KEY (viewer, peer))',
    );
    await sql(r'''
CREATE OR REPLACE FUNCTION public.person_visible_peers_symmetric(viewer_id text, ctx text)
RETURNS TABLE(peer_id text) LANGUAGE sql STABLE AS $$
  SELECT peer FROM public.test_visible WHERE viewer = viewer_id
$$
''');
  });

  Future<void> visible(
    List<String> peers, [
    String viewer = fieldViewer,
  ]) async {
    await sql('''
INSERT INTO public.test_visible VALUES ${peers.map((id) => "('$viewer', '$id')").join(',')}
''');
    await sql('DELETE FROM public.person_visible_set_cache');
  }

  setUp(() async {
    await sql('DELETE FROM public.vote_user');
    await sql('DELETE FROM public.test_visible');
    await visible([fieldAuthor, ann]);
  });

  Future<void> participant(
    String id,
    String who, {
    int role = BeaconParticipantRoleBits.helper,
    DateTime? created,
  }) => sql('''
INSERT INTO public.beacon_participant (beacon_id, user_id, room_access, role, created_at)
VALUES ('$id', '$who', 3, $role, '${(created ?? _time(0)).toIso8601String()}')
ON CONFLICT (beacon_id, user_id) DO UPDATE SET room_access = 3, role = EXCLUDED.role
''');

  Future<_Admission> admit(
    String id,
    String who,
    int tick, {
    bool automatic = false,
  }) async {
    final at = _time(tick);
    await sql('''
INSERT INTO public.beacon_help_offer (beacon_id, user_id) VALUES ('$id', '$who')
''');
    await participant(id, who);
    await sql('''
INSERT INTO public.beacon_help_offer_admission_event
  (id, beacon_id, offer_user_id, actor_user_id, action, created_at)
SELECT 'E$id$who', id, '$who', ${automatic ? 'NULL' : 'user_id'},
       ${automatic ? 0 : 1}, '${at.toIso8601String()}'
FROM public.beacon WHERE id = '$id'
''');
    return (id, at);
  }

  Future<_Admission> request(
    String id,
    int tick, {
    String author = fieldAuthor,
  }) async {
    await f.beacon(id, author: author);
    return admit(id, ann, tick);
  }

  test(
    'the server serves accepted friends independently of the Field activity flag',
    () async {
      if (Platform.environment['FIELD_ACTIVITY_ENABLED'] != 'true') {
        expect(getIt<Env>().fieldActivityEnabled, isFalse);
      }
      final row = await request(_a, 11);
      await _expectProjection({
        ann: [row],
      });
    },
  );

  group('Field people', () {
    for (final source in [
      'visible non-contact',
      'outgoing contact',
      'bond',
      'temporary forward',
    ]) {
      test('a $source alone includes the helper, but not a stranger', () async {
        switch (source) {
          case 'visible non-contact':
            await visible([bob]);
          case 'outgoing contact':
            await sql(
              "INSERT INTO public.vote_user (subject, object, amount) VALUES ('$fieldViewer', '$bob', 1)",
            );
            // The one-way contact is a separate population UNION, not a
            // symmetric peer. Prove the fixture exercises only that source.
            final contact = await f.db.execute(
              '''
WITH $fieldPopulationCtesSql
SELECT id FROM population WHERE id = '$bob'
  AND id NOT IN (SELECT id FROM visible UNION SELECT id FROM bond UNION SELECT id FROM temporary)
''',
              parameters: [fieldViewer, kConstellationContext],
            );
            expect(contact.single.single, bob);
          case 'bond':
            await f.beacon(_b, author: fieldOther);
            await participant(_b, fieldViewer);
            await participant(_b, bob);
            // The common room establishes the bond, not another Field entry.
            await f.hide(_b);
          case 'temporary forward':
            await f.beacon(_b, author: bob, forwarded: true);
        }
        await f.beacon(_a);
        final row = await admit(_a, bob, 12);
        await admit(_a, fieldStranger, 13);
        await _expectProjection(
          {
            bob: [row],
          },
          denied: [fieldStranger],
        );
      });
    }

    test(
      'two viewers of the same room see different helpers, representatives and counts',
      () async {
        await visible([bob]);
        await visible([fieldAuthor, ann, cat], fieldOther);
        final shared = await request(_a, 1);
        final firstOnly = await admit(_a, bob, 2);
        final secondOnly = await admit(_a, cat, 3);
        final newer = await request(_b, 4);
        await f.hide(_b);
        await _expectProjection(
          {
            bob: [firstOnly],
            ann: [shared],
          },
          denied: [cat],
        );
        await _expectProjection(
          {
            ann: [newer, shared],
            cat: [secondOnly],
          },
          viewer: fieldOther,
          denied: [bob],
        );
      },
    );

    test(
      'all five helpers appear, including those outside the name preview',
      () async {
        await visible([bob, cat, fieldOther, fieldStranger]);
        await f.beacon(_a);
        final people = [ann, bob, cat, fieldOther, fieldStranger];
        for (final (i, person) in people.indexed) {
          await admit(_a, person, i + 1);
        }
        await _expectProjection({
          for (final (i, person) in people.indexed.toList().reversed)
            person: [(_a, _time(i + 1))],
        });
      },
    );

    test('the graph camera cannot truncate visible friends', () async {
      final ids = [
        for (var i = 0; i <= kConstellationPeerCap; i++)
          'Uwide${i.toString().padLeft(8, '0')}',
      ];
      await sql('''
INSERT INTO public."user" (id, display_name, public_key)
SELECT id, id, 'pk-' || id FROM unnest(ARRAY[${ids.map((id) => "'$id'").join(',')}]) AS id
''');
      await visible(ids);
      await f.beacon(_a);
      await sql('''
INSERT INTO public.beacon_participant (beacon_id, user_id, room_access, created_at)
SELECT '$_a', peer, 3, '${_time(9).toIso8601String()}' FROM public.test_visible WHERE peer LIKE 'Uwide%'
''');
      expect(await _friends(), [for (final id in ids) (id, (_a, _time(9)), 0)]);
      final page = await _requests(ids.last);
      expect(page.requests, [(_a, _time(9))]);
      expect(page.nextCursor, isNull);
    });

    test(
      'neither the viewer nor the author is a friend on their own row',
      () async {
        final row = await request(_a, 5);
        await participant(_a, fieldAuthor);
        await admit(_a, fieldViewer, 7);
        await _expectProjection(
          {
            ann: [row],
          },
          denied: [fieldAuthor, fieldViewer],
        );
      },
    );
  });

  group('Field Requests', () {
    for (final status in [0, 1, 2, 3, 5, 6, 7, 8]) {
      test(
        'only an open-family Request contributes at status $status',
        () async {
          final keep = await request(_a, 1);
          await f.beacon(
            _b,
            status: status,
            forwarded: status != 2 && status != 3,
          );
          final candidate = await admit(_b, ann, 2);
          final expected = {
            ann: [
              if ([0, 7, 8].contains(status)) candidate,
              keep,
            ],
          };
          await _expectProjection(expected);
          await f.pin(_b);
          await _expectProjection(expected);
        },
      );
    }

    test('a readable unpublished open row is not a publication', () async {
      final keep = await request(_a, 1);
      await f.beacon(_b, published: false, author: fieldViewer);
      await admit(_b, ann, 2);
      expect(await f.readable(_b), isTrue);
      await _expectProjection({
        ann: [keep],
      });
    });

    test(
      'a readable Post contributes neither before nor after pinning',
      () async {
        final keep = await request(_a, 1);
        await sql('''
INSERT INTO public.beacon (id, user_id, title, description, kind, is_discoverable, published_at, expires_at)
VALUES ('$_b', '$fieldAuthor', '', '', 1, false, now(), now() + interval '30 days')
''');
        await f.forward(_b, fieldAuthor, fieldViewer);
        // Posts cannot take offers. An admitted participant still must not leak.
        await participant(_b, ann, created: _time(3));
        expect(await f.readable(_b), isTrue);
        await _expectProjection({
          ann: [keep],
        });
        await f.pin(_b);
        await _expectProjection({
          ann: [keep],
        });
      },
    );

    test(
      'only a live, readable pin of this viewer adds a private visible-author Request',
      () async {
        await f.beacon(_a, discoverable: false, forwarded: true);
        final pinned = await admit(_a, ann, 1);
        await f.beacon(_b, discoverable: false);
        await f.pin(_b);
        await admit(_b, ann, 2);
        expect(await f.readable(_b), isFalse);
        expect(await f.readable(_a), isTrue);
        await _expectProjection({}, denied: [ann]);
        await sql(
          "INSERT INTO public.beacon_pinned (user_id, beacon_id) VALUES ('$fieldAuthor', '$_a')",
        );
        await _expectProjection({}, denied: [ann]);
        await f.pin(_a);
        await _expectProjection({
          ann: [pinned],
        });
        await sql(
          "DELETE FROM public.beacon_pinned WHERE user_id = '$fieldViewer' AND beacon_id = '$_a'",
        );
        expect(await f.readable(_a), isTrue);
        await _expectProjection({}, denied: [ann]);
      },
    );

    test('the Request explaining a temporary peer needs no pin', () async {
      await f.beacon(
        _a,
        author: fieldOther,
        discoverable: false,
        forwarded: true,
      );
      // Ann is already visible. Here the temporary peer is the author;
      // the Field people group separately tests a temporary helper.
      final row = await admit(_a, ann, 8);
      await _expectProjection({
        ann: [row],
      });
    });

    test(
      'friends helping on the viewer’s own private Request appear',
      () async {
        await f.beacon(_a, author: fieldViewer, discoverable: false);
        final row = await admit(_a, ann, 8);
        await _expectProjection({
          ann: [row],
        });
      },
    );
  });

  group('Current accepted helpers', () {
    Future<void> offer() async {
      await f.forward(_b, fieldAuthor, ann);
      await getIt<HelpOfferCase>().offerHelp(beaconId: _b, userId: ann);
    }

    Future<void> accept() async {
      await getIt<CoordinationCase>().acceptHelpOffer(
        beaconId: _b,
        offerUserId: ann,
        actorUserId: fieldAuthor,
      );
    }

    Future<void> remove() async {
      await getIt<CoordinationCase>().removeFromRoom(
        beaconId: _b,
        offerUserId: ann,
        actorUserId: fieldAuthor,
        reason: 'Change of plan',
      );
    }

    Future<void> release() async {
      await getIt<CoordinationCase>().releaseCommitment(
        beaconId: _b,
        offerUserId: ann,
        authorUserId: fieldAuthor,
        reason: 'No longer needed',
      );
    }

    Future<void> withdraw() => getIt<HelpOfferCase>().withdraw(
      beaconId: _b,
      userId: ann,
      withdrawReason: 'timing',
    );

    for (final state in [
      'pending',
      'declined',
      'withdrawn',
      'removed',
      'released',
      'pending again after withdrawal',
      'pending again after release',
    ]) {
      test('a helper who is $state adds no Request to their list', () async {
        final keep = await request(_a, 1);
        await f.beacon(_b);
        await offer();
        switch (state) {
          case 'pending':
            break;
          case 'declined':
            await getIt<CoordinationCase>().declineHelpOffer(
              beaconId: _b,
              offerUserId: ann,
              actorUserId: fieldAuthor,
              reason: 'Another plan',
            );
          case 'removed':
            await accept();
            await remove();
          case 'withdrawn':
          case 'pending again after withdrawal':
            await accept();
            await withdraw();
          case 'released':
          case 'pending again after release':
            await accept();
            await release();
        }
        if (state.startsWith('pending again')) {
          await getIt<HelpOfferCase>().offerHelp(beaconId: _b, userId: ann);
          expect(
            await f.db.execute('''
SELECT 1 FROM public.beacon_help_offer WHERE user_id = '$ann' AND beacon_id = '$_b' AND status = 0
'''),
            hasLength(1),
          );
        }
        expect(
          await f.db.execute('''
SELECT 1 FROM public.beacon_admitted_helper WHERE user_id = '$ann' AND beacon_id = '$_b'
'''),
          isEmpty,
        );
        await _expectProjection({
          ann: [keep],
        });
      });
    }

    test(
      'accepting a new offer after release restores the helper once at the new decision time',
      () async {
        await f.beacon(_b);
        await offer();
        await accept();
        await release();
        await getIt<HelpOfferCase>().offerHelp(beaconId: _b, userId: ann);
        await accept();
        final decisions = await f.db.execute('''
SELECT created_at FROM public.beacon_help_offer_admission_event
WHERE beacon_id = '$_b' AND offer_user_id = '$ann' AND action IN (0, 1)
ORDER BY seq DESC
''');
        expect(decisions.length, greaterThanOrEqualTo(2));
        final latest = (decisions.first.single! as DateTime).toUtc();
        await _expectProjection({
          ann: [(_b, latest)],
        });
      },
    );

    test('an admission decision cannot restore revoked room access', () async {
      final keep = await request(_a, 1);
      await request(_b, 2);
      await sql(
        "UPDATE public.beacon_participant SET room_access = 0 WHERE beacon_id = '$_b' AND user_id = '$ann'",
      );
      await _expectProjection({
        ann: [keep],
      });
    });

    test('automatic acceptance uses the exact admitting event time', () async {
      await f.beacon(_a);
      final row = await admit(_a, ann, 731, automatic: true);
      await _expectProjection({
        ann: [row],
      });
    });

    test(
      'a preapproved invitation dates participation from acceptance, not delivery',
      () async {
        await f.beacon(_b);
        await sql('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES ('$fieldAuthor', '$ann', 1), ('$ann', '$fieldAuthor', 1)
''');
        await getIt<ForwardCase>().forward(
          senderId: fieldAuthor,
          beaconId: _b,
          recipientIds: [ann],
          preapprove: true,
        );
        await getIt<HelpOfferCase>().offerHelp(beaconId: _b, userId: ann);
        final decision = await f.db.execute('''
SELECT e.created_at FROM public.beacon_help_offer_admission_event e
JOIN public.beacon_forward_edge f ON f.beacon_id = e.beacon_id AND f.recipient_id = e.offer_user_id
WHERE e.beacon_id = '$_b' AND e.offer_user_id = '$ann' AND e.action IN (0, 1)
  AND f.preapproval_consumed_at IS NOT NULL
ORDER BY e.seq DESC LIMIT 1
''');
        final time = (decision.single.single! as DateTime).toUtc();
        await _expectProjection({
          ann: [(_b, time)],
        });
      },
    );

    test(
      'readmission uses the last acceptance by sequence exactly once, even after edits',
      () async {
        await f.beacon(_b);
        await offer();
        await accept();
        await remove();
        await accept();
        final history = await f.db.execute('''
SELECT seq, action FROM public.beacon_help_offer_admission_event
WHERE beacon_id = '$_b' AND offer_user_id = '$ann' ORDER BY seq
''');
        expect(history.map((r) => r[1]), [1, 3, 1]);
        Future<void> dateDecisions(List<int> ticks) async {
          for (final (index, row) in history.indexed) {
            final at = _time(ticks[index]);
            await sql(
              "UPDATE public.beacon_help_offer_admission_event SET created_at = '${at.toIso8601String()}' WHERE seq = ${row[0]}",
            );
          }
        }

        final newer = await request(_a, 412);
        await dateDecisions([409, 410, 413]);
        await _expectProjection({
          ann: [(_b, _time(413)), newer],
        });
        // Clock skew: max(created_at) would now choose the first acceptance.
        await dateDecisions([990, 991, 411]);
        final expected = {
          ann: [newer, (_b, _time(411))],
        };
        await _expectProjection(expected);
        await getIt<HelpOfferCase>().offerHelp(
          beaconId: _b,
          userId: ann,
          message: 'Different tools',
        );
        await _expectProjection(expected);
        await sql(
          "UPDATE public.beacon_participant SET updated_at = clock_timestamp() WHERE beacon_id = '$_b' AND user_id = '$ann'",
        );
        await _expectProjection(expected);
      },
    );

    test(
      'legacy admitted helpers and stewards use creation time; addressees do not count',
      () async {
        await visible([bob, cat]);
        await f.beacon(_a);
        await participant(_a, ann, created: _time(36));
        await participant(
          _a,
          bob,
          role: BeaconParticipantRoleBits.steward,
          created: _time(35),
        );
        await participant(
          _a,
          cat,
          role: BeaconParticipantRoleBits.addressee,
          created: _time(37),
        );
        await _expectProjection(
          {
            ann: [(_a, _time(36))],
            bob: [(_a, _time(35))],
          },
          denied: [cat],
        );
      },
    );
  });

  group('Visibility before grouping', () {
    test(
      'mixed exclusions leave only the authorized friend and no additional Requests',
      () async {
        await visible([bob, cat, fieldOther, fieldStranger]);
        final keep = await request(_a, 1);
        await admit(_a, bob, 2);
        await admit(_a, cat, 3);
        await f.block(bob, fieldViewer);
        Future<void> hidePerson(String id) async {
          await sql(
            "INSERT INTO public.field_hidden (viewer_id, target_kind, target_id) VALUES ('$fieldViewer', 2, '$id')",
          );
          final hidden = await f.db.execute(
            "SELECT public.field_item_hidden('$fieldViewer', 2, '$id')",
          );
          expect(hidden.single.single, isTrue);
        }

        await hidePerson(cat);
        await request(_b, 4, author: fieldOther);
        await hidePerson(
          fieldOther,
        ); // Exclude _b because its author is hidden.
        await request(_c, 5, author: fieldStranger);
        await f.block(fieldStranger, fieldViewer);
        await request(_d, 6);
        await f.hide(_d);
        const private = 'Bfriends00005';
        await f.beacon(private, discoverable: false);
        await admit(private, ann, 7);
        await f.pin(private);
        expect(await f.readable(private), isFalse);
        await _expectProjection(
          {
            ann: [keep],
          },
          denied: [bob, cat],
        );
      },
    );

    for (final (from, to, pair) in [
      (fieldViewer, ann, 'viewer blocks helper'),
      (ann, fieldViewer, 'helper blocks viewer'),
      (fieldViewer, fieldAuthor, 'viewer blocks author'),
      (fieldAuthor, fieldViewer, 'author blocks viewer'),
      (fieldAuthor, ann, 'author blocks helper'),
      (ann, fieldAuthor, 'helper blocks author'),
    ]) {
      test('$pair removes every affected participation immediately', () async {
        await visible([fieldOther]);
        final keep = await request(_a, 1, author: fieldOther);
        final blocked = await request(_b, 2);
        await _expectProjection({
          ann: [blocked, keep],
        });
        await f.block(from, to);
        if (from != fieldAuthor && to != fieldAuthor) {
          await _expectProjection({}, denied: [ann]);
        } else {
          await _expectProjection({
            ann: [keep],
          });
          await f.hide(_a);
          await _expectProjection({}, denied: [ann]);
        }
      });
    }

    for (final exclusion in [
      'Request hide',
      'inbox rejection',
      'hidden author',
      'hidden helper',
    ]) {
      test('$exclusion affects only the viewer who set it', () async {
        await visible([fieldStranger]);
        final keep = await request(_a, 1, author: fieldStranger);
        await f.beacon(_b, forwarded: true);
        await f.forward(_b, fieldAuthor, fieldOther);
        final hidden = await admit(_b, ann, 2);
        Future<void> exclude(String viewer) async {
          if (exclusion == 'inbox rejection') {
            final rows = await f.db.execute('''
UPDATE public.inbox_item SET status = 2 WHERE user_id = '$viewer' AND beacon_id = '$_b' RETURNING beacon_id
''');
            expect(rows.single.single, _b);
          } else {
            final (kind, target) = switch (exclusion) {
              'hidden author' => (2, fieldAuthor),
              'hidden helper' => (2, ann),
              _ => (0, _b),
            };
            await sql(
              "INSERT INTO public.field_hidden (viewer_id, target_kind, target_id) VALUES ('$viewer', $kind, '$target')",
            );
          }
        }

        await exclude(fieldOther);
        await _expectProjection({
          ann: [hidden, keep],
        });
        await exclude(fieldViewer);
        if (exclusion == 'hidden helper') {
          await _expectProjection({}, denied: [ann]);
        } else {
          await _expectProjection({
            ann: [keep],
          });
        }
      });
    }

    test('a later addressed forward invalidates a Request hide', () async {
      final keep = await request(_a, 1);
      final restored = await request(_b, 2);
      await f.hide(_b);
      await _expectProjection({
        ann: [keep],
      });
      await f.forward(_b, fieldAuthor, fieldViewer);
      await _expectProjection({
        ann: [restored, keep],
      });
    });

    for (final name in ['', ' \t\n ']) {
      test(
        'a helper with ${name.isEmpty ? 'an empty' : 'a whitespace-only'} name is absent from both reads',
        () async {
          await visible([bob]);
          final keep = await request(_a, 1);
          await admit(_a, bob, 2);
          await admit(_a, fieldStranger, 3);
          final original = await f.db.execute(
            r'SELECT display_name FROM public."user" WHERE id = $1',
            parameters: [bob],
          );
          Future<void> rename(Object? value) => f.db.execute(
            r'UPDATE public."user" SET display_name = $1 WHERE id = $2',
            parameters: [value, bob],
          );
          addTearDown(() => rename(original.single.single));
          await rename(name);
          await _expectProjection(
            {
              ann: [keep],
            },
            denied: [bob, fieldStranger],
          );
        },
      );
    }
  });

  group('Representatives and expansion', () {
    test(
      'four Requests give three additional; losing the newest promotes the next and leaves two additional',
      () async {
        final oldest = await request(_a, 1);
        await _expectProjection({
          ann: [oldest],
        });
        final second = await request(_c, 2);
        final third = await request(_d, 3);
        final newest = await request(_b, 4);
        await _expectProjection({
          ann: [newest, third, second, oldest],
        });
        await f.hide(_b);
        await _expectProjection({
          ann: [third, second, oldest],
        });
      },
    );

    test(
      'one microsecond puts a later helper ahead of a smaller person ID',
      () async {
        await visible([bob]);
        final earlier = await request(_a, 110);
        final later = await admit(_a, bob, 111);
        await _expectProjection({
          bob: [later],
          ann: [earlier],
        });
      },
    );

    test(
      'IDs break exact ties, not microsecond differences, before and after read marks',
      () async {
        await visible([bob, cat]);
        final older = await request(_a, 211);
        // The tied people's Request IDs disagree with their person IDs.
        final ahead = await admit(_a, cat, 212);
        final tiedLaterId = await request(_d, 212);
        final tiedEarlierId = await request(_c, 212);
        final behind = await admit(_a, bob, 211);
        final expected = {
          ann: [tiedEarlierId, tiedLaterId, older],
          cat: [ahead],
          bob: [behind],
        };
        await _expectProjection(expected);
        await _expectProjection(expected);
        for (final id in [_c, _d, _a]) {
          await markDashboardRead(DashboardEventIdentity.newRequest(id));
          await _expectProjection(expected);
        }
      },
    );

    for (final size in [1, 2]) {
      for (final insert in [false, true]) {
        test(
          'equal-time pages of $size exhaust each Request once${insert ? ' despite a newer admission' : ''}',
          () async {
            for (final id in _four.reversed) {
              await request(id, 567);
            }
            final rows = [for (final id in _four) (id, _time(567))];
            await _expectProjection({ann: rows});
            Object? cursor;
            for (var start = 0; start < rows.length; start += size) {
              final page = await _requests(ann, limit: size, cursor: cursor);
              expect(page.requests, rows.sublist(start, start + size));
              cursor = page.nextCursor;
              if (start + size == rows.length) {
                expect(cursor, isNull);
              } else {
                expect(cursor, isNotNull);
              }
              if (insert && start == 0) {
                final newer = await request('Bfriends00005', 568);
                await _expectProjection({
                  ann: [newer, ...rows],
                });
              }
            }
          },
        );
      }
    }

    test(
      'an old cursor cannot reveal a pinned Request after loss of its only grant',
      () async {
        final newest = await request(_a, 3);
        await f.beacon(
          _b,
          author: fieldOther,
          discoverable: false,
          forwarded: true,
        );
        await f.pin(_b);
        final revocable = await admit(_b, ann, 2);
        final last = await request(_c, 1);
        await _expectProjection({
          ann: [newest, revocable, last],
        });
        final first = await _requests(ann, limit: 1);
        expect(first.requests, [newest]);
        expect(first.nextCursor, isNotNull);
        await sql('''
UPDATE public.beacon_forward_edge SET cancelled_at = now()
WHERE beacon_id = '$_b' AND recipient_id = '$fieldViewer'
''');
        expect(await f.readable(_b), isFalse);
        final next = await _requests(ann, limit: 1, cursor: first.nextCursor);
        expect(next.requests, [last]);
        expect(next.nextCursor, isNull);
        await _expectProjection({
          ann: [newest, last],
        });
      },
    );

    test(
      'self, strangers, blocked and unknown people give indistinguishable empty pages',
      () async {
        await visible([bob]);
        final keep = await request(_a, 1);
        await admit(_a, bob, 2);
        await admit(_a, fieldStranger, 3);
        await f.beacon(_b);
        await admit(_b, fieldViewer, 4);
        await f.block(bob, fieldViewer);
        await _expectProjection(
          {
            ann: [keep],
          },
          denied: [fieldViewer, fieldStranger, bob, 'Uunknown00001'],
        );
      },
    );
  });
}
