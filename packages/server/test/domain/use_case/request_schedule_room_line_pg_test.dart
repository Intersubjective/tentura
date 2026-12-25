@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/beacon_thread_record.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';

import '../../agent/requests/mcp_request_closure_pg_fixture.dart';
import '../../agent/requests/mcp_request_pg_fixture.dart';

// The wire contract shared with the client. Its side of the same contract is
// read in packages/client/test/features/beacon_threads/ui/widget/
// room_message_tile_system_line_test.dart.
const _scheduleChangedMarker = 21;
const _requestEditedKind = 8;

final _start = DateTime.utc(2099, 9, 10, 9);
final _newStart = DateTime.utc(2099, 9, 11, 9);
final _end = DateTime.utc(2099, 9, 20, 18);

// A day picked west or east of UTC: its cutoff falls on another UTC day.
final _pickedDay = DateTime.utc(2099, 9, 12);
final _pickedDayCutoff = DateTime.utc(2099, 9, 11, 21, 59, 59);

typedef _Line = ({
  String id,
  String? author,
  String body,
  int? marker,
  int? kind,
  Map<String, dynamic> payload,
  DateTime createdAt,
});

/// Every message of the Request's General chat, so that a duplicate written
/// under any other marker is counted too.
Future<List<_Line>> _chat(RequestPgFixture data, String id) async {
  final rows = await data.mcp.oauth.query(
    '''
SELECT id, author_id, body, semantic_marker, system_message_kind,
       system_payload::text, created_at
FROM public.beacon_room_message
WHERE beacon_id = @id AND thread_item_id IS NULL
ORDER BY created_at, id
''',
    {'id': id},
  );
  return [
    for (final row in rows)
      (
        id: row[0]! as String,
        author: row[1] as String?,
        body: row[2]! as String,
        marker: row[3] as int?,
        kind: row[4] as int?,
        payload: switch (row[5]) {
          final String raw => jsonDecode(raw) as Map<String, dynamic>,
          _ => const {},
        },
        createdAt: row[6]! as DateTime,
      ),
  ];
}

Future<List<_Line>> _added(
  RequestPgFixture data,
  String id,
  List<_Line> before,
) async {
  final known = {for (final line in before) line.id};
  return [
    for (final line in await _chat(data, id))
      if (!known.contains(line.id)) line,
  ];
}

Future<List<Object?>> _dates(RequestPgFixture data, String id) async =>
    (await data.mcp.oauth.query(
      'SELECT start_at::text, end_at::text, deadline_date::text '
      'FROM public.beacon WHERE id = @id',
      {'id': id},
    )).single.toList();

Future<void> _setDates(
  RequestPgFixture data,
  String id, {
  DateTime? startAt,
  DateTime? endAt,
  String? deadlineDate,
}) => data.mcp.oauth.query(
  '''
UPDATE public.beacon SET start_at = @start::text::timestamptz,
  end_at = @end::text::timestamptz, deadline_date = @day::text::date
WHERE id = @id
''',
  {
    'id': id,
    'start': startAt?.toIso8601String(),
    'end': endAt?.toIso8601String(),
    'day': deadlineDate,
  },
);

/// Saves the Request as the author's edit screen does: every field is sent.
Future<void> _save(
  RequestPgFixture data,
  String id, {
  String description = 'Carry a desk to the library.',
  DateTime? startAt,
  DateTime? endAt,
  DateTime? deadlineDate,
}) => getIt<BeaconCase>().update(
  userId: data.owner,
  beaconId: id,
  title: 'Move the community desk',
  description: description,
  startAt: startAt,
  endAt: endAt,
  deadlineDate: deadlineDate,
);

void _expectScheduleLine(
  _Line line, {
  required String author,
  DateTime? startAt,
  DateTime? endAt,
  String? deadlineDate,
}) {
  expect(line.author, author);
  expect(line.body, isEmpty);
  expect(
    (line.marker, line.kind),
    (
      _scheduleChangedMarker,
      _requestEditedKind,
    ),
  );
  DateTime? instant(Object? raw) =>
      raw == null ? null : DateTime.parse(raw as String).toUtc();
  final day = line.payload['deadlineDate'] as String?;
  expect(
    (
      instant(line.payload['startAt']),
      instant(line.payload['endAt']),
      // The calendar day is what matters, not a trailing midnight.
      day?.split('T').first,
    ),
    (startAt, endAt, deadlineDate),
  );
}

/// The discussion unread count shown to [viewer] in the inbox.
Future<int> _unread(String id, String viewer) async {
  final context = await getIt<BeaconRoomCase>().inboxRoomContextBatch(
    userId: viewer,
    beaconIds: [id],
  );
  expect(context.single['isRoomMember'], isTrue);
  return context.single['roomUnreadCount']! as int;
}

Future<void> main() => RequestPgFixture.register('schedule_line', (fixture) {
  test('a new deadline adds one chat line with the picked day', () async {
    final data = fixture();
    final id = await data.seed(published: true);
    expect(await _chat(data, id), isEmpty);

    await _save(data, id, endAt: _pickedDayCutoff, deadlineDate: _pickedDay);

    final lines = await _chat(data, id);
    expect(lines, hasLength(1));
    _expectScheduleLine(
      lines.single,
      author: data.owner,
      endAt: _pickedDayCutoff,
      deadlineDate: '2099-09-12',
    );
  });

  test('a changed start alone adds one chat line with both dates', () async {
    final data = fixture();
    final id = await data.seed(published: true);
    await _setDates(data, id, startAt: _start, endAt: _end);

    await _save(data, id, startAt: _newStart, endAt: _end);

    final lines = await _chat(data, id);
    expect(lines, hasLength(1));
    _expectScheduleLine(
      lines.single,
      author: data.owner,
      startAt: _newStart,
      endAt: _end,
    );
  });

  test('a changed picked day with the same end adds one chat line', () async {
    final data = fixture();
    final id = await data.seed(published: true);
    await _setDates(
      data,
      id,
      endAt: _pickedDayCutoff,
      deadlineDate: '2099-09-11',
    );

    await _save(data, id, endAt: _pickedDayCutoff, deadlineDate: _pickedDay);

    final lines = await _chat(data, id);
    expect(lines, hasLength(1));
    _expectScheduleLine(
      lines.single,
      author: data.owner,
      endAt: _pickedDayCutoff,
      deadlineDate: '2099-09-12',
    );
  });

  test('removing the deadline adds one chat line without a date', () async {
    final data = fixture();
    final id = await data.seed(published: true);
    await _setDates(
      data,
      id,
      endAt: _pickedDayCutoff,
      deadlineDate: '2099-09-12',
    );

    await _save(data, id);

    expect(await _dates(data, id), [null, null, null]);
    final lines = await _chat(data, id);
    expect(lines, hasLength(1));
    _expectScheduleLine(lines.single, author: data.owner);
  });

  test('a deadline moved by an agent adds one chat line', () async {
    final data = fixture();
    final id = await data.seed(published: true);

    expectApplied(
      await data.call('tentura_request_edit', 'move-deadline', {
        'request_id': id,
        'end_at': _pickedDayCutoff.toIso8601String(),
        'deadline_date': '2099-09-12',
      }),
    );

    final lines = await _chat(data, id);
    expect(lines, hasLength(1));
    _expectScheduleLine(
      lines.single,
      author: data.owner,
      endAt: _pickedDayCutoff,
      deadlineDate: '2099-09-12',
    );
  });

  for (final (dates, startAt, endAt, day) in [
    ('no dates', null, null, null),
    ('a start and an end', _start, _pickedDayCutoff, null),
    ('a picked day', null, _pickedDayCutoff, _pickedDay),
  ]) {
    test('a new description on a Request with $dates adds no chat line, '
        'a new deadline after it adds one', () async {
      final data = fixture();
      final id = await data.seed(published: true);
      // Set directly, so no schedule line was ever written for this Request.
      await _setDates(
        data,
        id,
        startAt: startAt,
        endAt: endAt,
        deadlineDate: day?.toIso8601String().split('T').first,
      );
      final oldDates = await _dates(data, id);

      await _save(
        data,
        id,
        description: 'Bring gloves.',
        startAt: startAt,
        endAt: endAt,
        deadlineDate: day,
      );

      expect((await data.row(id))['description'], 'Bring gloves.');
      expect(await _dates(data, id), oldDates);
      expect(await _chat(data, id), isEmpty, reason: 'only the text changed');

      await _save(
        data,
        id,
        description: 'Bring gloves.',
        startAt: startAt,
        endAt: _end,
      );
      final lines = await _chat(data, id);
      expect(lines, hasLength(1), reason: 'the deadline changed');
      _expectScheduleLine(
        lines.single,
        author: data.owner,
        startAt: startAt,
        endAt: _end,
      );
    });
  }

  test(
    'a run of deadline changes stays one line with the newest date',
    () async {
      final data = fixture();
      final id = await data.seed(published: true);

      await _save(data, id, endAt: _pickedDayCutoff, deadlineDate: _pickedDay);
      await _save(data, id, startAt: _start, endAt: _end);

      final lines = await _chat(data, id);
      expect(lines, hasLength(1));
      _expectScheduleLine(
        lines.single,
        author: data.owner,
        startAt: _start,
        endAt: _end,
      );
    },
  );

  test('saving with unchanged dates leaves the schedule line alone', () async {
    final data = fixture();
    final id = await data.seed(published: true);
    await _save(data, id, endAt: _pickedDayCutoff, deadlineDate: _pickedDay);
    final written = await _chat(data, id);
    expect(written, hasLength(1), reason: 'the date change itself is told');

    await _save(
      data,
      id,
      description: 'Bring gloves.',
      endAt: _pickedDayCutoff,
      deadlineDate: _pickedDay,
    );

    expect((await data.row(id))['description'], 'Bring gloves.');
    final after = await _chat(data, id);
    expect(after, hasLength(1));
    expect(after.single.id, written.single.id);
    expect(after.single.createdAt, written.single.createdAt);
    expect(after.single.payload, written.single.payload);
  });

  test(
    'editing and publishing a draft with a deadline stays silent until the '
    'published deadline changes',
    () async {
      final data = fixture();
      final id = await data.seed(published: false);
      final beacons = getIt<BeaconCase>();

      await beacons.updateDraft(
        userId: data.owner,
        beaconId: id,
        title: 'Move the community desk',
        description: 'Carry a desk to the library.',
        endAt: _pickedDayCutoff,
        deadlineDate: _pickedDay,
      );
      expect((await _dates(data, id)).last, '2099-09-12');
      expect(await _chat(data, id), isEmpty, reason: 'draft edit');

      await beacons.publishDraft(userId: data.owner, beaconId: id);
      expect((await data.row(id))['published_at'], isNotNull);
      expect(await _chat(data, id), isEmpty, reason: 'publication');

      await _save(data, id, endAt: _end);
      final lines = await _chat(data, id);
      expect(lines, hasLength(1), reason: 'change after publication');
      _expectScheduleLine(lines.single, author: data.owner, endAt: _end);
    },
  );

  test('a save that fails keeps the old dates and adds no line', () async {
    final data = fixture();
    final id = await data.seed(published: true);
    await _setDates(data, id, startAt: _start, endAt: _end);
    // A committed helper is told about a new deadline, so the same save also
    // records that notice.
    await data.admitCommitters(id, count: 1);
    final oldDates = await _dates(data, id);
    final oldChat = await _chat(data, id);

    Future<void> dropRefusal() => data.mcp.oauth.query(
      'DROP FUNCTION IF EXISTS public.test_refuse_schedule_save() CASCADE',
    );
    addTearDown(dropRefusal);
    // The row already exists when each trigger refuses the save: first the
    // chat line itself, then the helper's notice from the same save
    // (attention_occurrence is where notices are stored).
    for (final table in ['beacon_room_message', 'attention_occurrence']) {
      await data.mcp.oauth.query("""
CREATE FUNCTION public.test_refuse_schedule_save() RETURNS trigger
LANGUAGE plpgsql AS 'BEGIN RAISE EXCEPTION ''save refused''; END'
""");
      await data.mcp.oauth.query('''
CREATE TRIGGER test_refuse_schedule_save AFTER INSERT ON public.$table
FOR EACH ROW EXECUTE FUNCTION public.test_refuse_schedule_save()
''');
      await expectLater(
        _save(data, id, startAt: _newStart, endAt: _pickedDayCutoff),
        throwsA(anything),
        reason: 'the save writes to $table',
      );
      expect(await _dates(data, id), oldDates, reason: table);
      expect(await _added(data, id, oldChat), isEmpty, reason: table);
      await dropRefusal();
    }

    // Only the refusal stood in the way.
    await _save(data, id, startAt: _newStart, endAt: _pickedDayCutoff);
    expect(await _added(data, id, oldChat), hasLength(1));
  });

  test(
    'a helper sees the schedule line but only a message is unread',
    () async {
      final data = fixture();
      final id = await data.seed(published: true);
      final helper = (await data.admitCommitters(id, count: 1)).first;
      final room = getIt<BeaconRoomCase>();
      expect(await _unread(id, helper), 0);
      final before = await _chat(data, id);

      await _save(data, id, endAt: _pickedDayCutoff, deadlineDate: _pickedDay);

      final line = (await _added(data, id, before)).single;
      final visible = (await room.listMessages(
        beaconId: id,
        userId: helper,
      )).singleWhere((message) => message['id'] == line.id);
      expect(visible['semanticMarker'], _scheduleChangedMarker);
      expect(
        jsonDecode(visible['systemPayloadJson']! as String),
        line.payload,
      );
      expect(await _unread(id, helper), 0);
      // The thread list still opens when this line is the newest message.
      final general = (await room.listThreads(
        beaconId: id,
        userId: helper,
      )).singleWhere((thread) => thread.threadId == 'general');
      expect(
        (general.unreadCount, general.lastMessagePreview?.kind),
        (0, ThreadMessagePreviewKind.text),
      );

      await room.createMessage(
        beaconId: id,
        userId: data.owner,
        body: 'See you at the library.',
      );
      expect(await _unread(id, helper), 1);
    },
  );
});
