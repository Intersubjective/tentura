@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/capability/capability_event_source.dart';
import 'package:tentura_server/domain/port/person_capability_event_repository_port.dart';
import 'package:tentura_server/domain/use_case/capability_case.dart';

import '../../support/forward_preapproval_pg_fixture.dart';
import '../grants/agent_grants_pg_fixture.dart';

Future<void> main() => registerGrantTests('forward reason visibility', (
  fixture,
) {
  late ForwardShare share;
  late String sender;
  late String recipient;
  late String senderJwt;
  late String recipientJwt;
  late Map<String, Object?> inboundReason;
  late Map<String, Object?> alternateReason;
  late Map<String, Object?> onwardReason;
  late List<List<Object?>> originalEvents;

  // The GraphQL reason field was retired. The historical read still enforces
  // visibility per forward edge, independently of access to the Request.
  Future<List<Map<String, Object?>>> reasons(String viewerId) async {
    final rows = await getIt<PersonCapabilityEventRepositoryPort>()
        .fetchForwardReasonsByBeaconId(beaconId: share.id, viewerId: viewerId);
    return [
      for (final row in rows)
        {
          'senderId': row.observerId,
          'recipientId': row.subjectId,
          'slugs': row.slugs,
        },
    ];
  }

  Future<Map<String, Object?>> recordHistoricalReason(
    String from,
    String to,
    String slug,
  ) async {
    // New shares no longer write reason events; this is historical data.
    await getIt<CapabilityCase>().recordForwardReasons(
      observerId: from,
      subjectId: to,
      beaconId: share.id,
      slugs: [slug],
    );
    return {
      'senderId': from,
      'recipientId': to,
      'slugs': [slug],
    };
  }

  Future<List<List<Object?>>> reasonEvents() async => [
    for (final row in await share.api.oauth.query(
      '''
SELECT id, observer_user_id, subject_user_id, tag_slug, deleted_at
FROM public.person_capability_event
WHERE beacon_id = @request AND source_type = @source
ORDER BY id
''',
      {
        'request': share.id,
        'source': CapabilityEventSource.forwardReason.dbValue,
      },
    ))
      row.toList(),
  ];

  Future<Map<String, Object?>> onwardEdge() async =>
      (await share.api.oauth.query(
        '''
SELECT id, cancelled_at, recipient_read_at FROM public.beacon_forward_edge
WHERE beacon_id = @request AND sender_id = @sender AND recipient_id = @recipient
''',
        {'request': share.id, 'sender': sender, 'recipient': recipient},
      )).single.toColumnMap();

  Future<bool> canReadRequest(String viewer) async =>
      (await share.api.oauth.query(
            'SELECT public.beacon_can_read_content(@request, @viewer)',
            {'request': share.id, 'viewer': viewer},
          )).single.single!
          as bool;

  setUp(() async {
    final api = fixture();
    share = await ForwardShare.create(api);
    sender = await share.recipient();
    recipient = await share.recipient(sender: sender);
    // Give the final recipient independent Request access from the author.
    await api.oauth.query(
      '''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@author, @recipient, 1), (@recipient, @author, 1)
''',
      {'author': grantOwner, 'recipient': recipient},
    );
    senderJwt = await api.humanJwt(user: sender);
    recipientJwt = await api.humanJwt(user: recipient);
    await share.forward(sender);
    await share.forward(recipient, jwt: senderJwt);
    await share.forward(recipient);
    inboundReason = await recordHistoricalReason(grantOwner, sender, 'tools');
    alternateReason = await recordHistoricalReason(
      grantOwner,
      recipient,
      'tools',
    );
    onwardReason = await recordHistoricalReason(sender, recipient, 'transport');
    originalEvents = await reasonEvents();
    expect(originalEvents, hasLength(3));
    expect(
      await reasons(sender),
      unorderedEquals([inboundReason, onwardReason]),
    );
    expect(
      await reasons(recipient),
      unorderedEquals([alternateReason, onwardReason]),
    );
    expect(
      await reasons(grantOwner),
      unorderedEquals([inboundReason, alternateReason]),
    );
  });

  Future<void> expectOnlyOnwardReasonHidden() async {
    expect(await canReadRequest(sender), isTrue);
    expect(await canReadRequest(recipient), isTrue);
    final senderRows = await reasons(sender);
    final recipientRows = await reasons(recipient);
    expect(await reasonEvents(), originalEvents);
    expect(
      [senderRows, recipientRows],
      [
        [inboundReason],
        [alternateReason],
      ],
    );
  }

  test(
    'cancelling one forward hides its reasons from both parties only',
    () async {
      final id = (await onwardEdge())['id'];
      await share.api.expectMutationSuccess(
        senderJwt,
        'mutation { beaconForwardCancel(id: "$id") }',
        'beaconForwardCancel',
      );
      expect((await onwardEdge())['cancelled_at'], isA<DateTime>());
      await expectOnlyOnwardReasonHidden();
    },
  );

  for (final senderBlocks in [false, true]) {
    test(
      '${senderBlocks ? 'Sender' : 'Recipient'} blocking hides reasons even for a forward already read',
      () async {
        await share.api.expectMutationSuccess(
          recipientJwt,
          'mutation { beaconForwardMarkRead(id: "${share.id}") }',
          'beaconForwardMarkRead',
        );
        expect((await onwardEdge())['recipient_read_at'], isA<DateTime>());
        final peer = senderBlocks ? recipient : sender;
        await share.api.expectMutationSuccess(
          senderBlocks ? senderJwt : recipientJwt,
          'mutation { userBlock(objectId: "$peer", cascadeMode: 0) }',
          'userBlock',
        );
        // Blocking an already-read forward does not cancel the edge.
        expect((await onwardEdge())['cancelled_at'], isNull);
        await expectOnlyOnwardReasonHidden();
      },
    );
  }

  test(
    'deleting the Request hides reasons even for uncancelled forwards',
    () async {
      await share.api.expectMutationSuccess(
        share.authorJwt,
        'mutation { beaconDeleteById(id: "${share.id}") }',
        'beaconDeleteById',
      );
      expect((await onwardEdge())['cancelled_at'], isNull);
      expect(await canReadRequest(sender), isFalse);
      expect(await canReadRequest(recipient), isFalse);
      expect(await canReadRequest(grantOwner), isFalse);
      final rowsByViewer = [
        for (final viewer in [sender, recipient, grantOwner])
          await reasons(viewer),
      ];
      expect(await reasonEvents(), originalEvents);
      expect(rowsByViewer, [isEmpty, isEmpty, isEmpty]);
    },
  );
});
