// The Forward page over the real path: only HTTP is faked, so the Ferry
// mappers, repositories, use cases, cubit and widgets under test are the
// production ones.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon/data/repository/post_bud_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/use_case/forward_case.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_row.dart';
import 'package:tentura/features/forward_candidate_context/data/repository/forward_candidate_context_repository.dart';
import 'package:tentura/features/forward_candidate_context/domain/use_case/load_forward_candidate_context_case.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../../support/constellation_field_wire_fixture.dart';
import '../../../support/fake_app_navigator.dart';
import '../../../support/phone_surface.dart';
import '../../../support/remote_wire_harness.dart';
import '../../../support/test_forward_case.dart';
import '../../../support/test_realtime_sync.dart';
import '../../../ui/effect/fake_ui_effect_port.dart';
import '../../people_tags/people_tags_json_fixture.dart';
import 'forward_transparency_harness.dart';
import 'forward_transparency_wire_fixture.dart';

const kWideForwardSurface = Size(1440, 900);

/// One `forwardCandidates` row as the server sends it. [kind] is the reach:
/// `direct`, `via_connection`, `via_request` or `wider`.
Map<String, dynamic> wireForwardPerson(
  String id,
  String name, {
  String kind = 'direct',
  String description = '',
  String? viaName,
  DateTime? pausedUntil,
  double score = 50,
}) {
  final direct = kind == 'direct';
  return {
    '__typename': 'v2_user',
    'id': id,
    'displayName': name,
    'handle': null,
    'description': description,
    'my_vote': direct ? 1 : 0,
    'trusts_viewer': direct,
    'is_mutual_friend': direct,
    'shares_active_context': false,
    'image': null,
    'scores': [
      {'src_score': score, 'dst_score': score},
    ],
    'user_presence': null,
    'user_availability': pausedUntil == null
        ? null
        : {
            'is_limited': true,
            'resume_on': pausedUntil.toIso8601String().substring(0, 10),
          },
    'forward_reach': {
      'kind': kind,
      'via_count': viaName == null ? 0 : 1,
      'via': [
        if (viaName != null)
          {'id': 'Uvia000000001', 'displayName': viaName, 'image': null},
      ],
      'shared_request_id': null,
      'shared_request_title': null,
    },
  };
}

/// One forward as `beaconForwardGraph` sends it. A null [senderName] is a
/// sender the viewer may not see.
Map<String, dynamic> wireForwardEdge(
  String senderId,
  String? senderName,
  String recipientId, {
  String createdAt = '2026-12-05T12:00:00Z',
}) => {
  '__typename': 'v2_ForwardGraphEdge',
  'id': 'E-$senderId-$recipientId',
  'beaconId': forwardRequestId,
  'senderId': senderId,
  'recipientId': recipientId,
  'parentEdgeId': null,
  'batchId': null,
  'createdAt': createdAt,
  'readAt': null,
  'preapprovedAt': null,
  'preapprovalConsumedAt': null,
  'preapprovalRevokedAt': null,
  'recipientPreapproved': false,
  'declinedInvite': false,
  'forwardedOn': false,
  'offerStatus': 'none',
  'sender': {
    '__typename': 'v2_HelpPathNode',
    'userId': senderName == null ? null : senderId,
    'displayName': senderName,
    'anonymousCount': senderName == null ? 1 : 0,
  },
  'recipient': {
    '__typename': 'v2_HelpPathNode',
    'userId': recipientId,
    'displayName': recipientId,
    'anonymousCount': 0,
  },
};

/// The link the server makes for person [phantomId].
String forwardPhantomLink(String phantomId) =>
    '/invite/I-$phantomId?r=$forwardRequestId';

/// Mutable server state behind the Forward page.
class ForwardScreenWire {
  ForwardScreenWire({required this.people});

  List<Map<String, dynamic>> people;

  /// `BeaconInvolvement` lists by field name, e.g. `forwardedToIds`.
  final involvement = <String, List<Object>>{};

  /// Own tag name → member ids; the tag id is `T-<name>`.
  final tags = <String, List<String>>{};

  /// Ids suggested from the viewer's similar past Requests.
  final suggested = <String>[];

  /// Edges of the forward graph, see [wireForwardEdge].
  final edges = <Map<String, dynamic>>[];

  /// Whether the Request is the viewer's own.
  bool authoredByViewer = false;
  bool viewerCanForward = true;
  bool servesPost = false;
  String accountId = forwardViewer.id;

  /// Lets a test model a server-side eligibility change on creation.
  void Function(String id, String name)? afterPhantomCreate;
  static const createdPhantomId = 'PHcreated00001';

  /// Wrap an individual response (for instance to delay delivery of a snapshot).
  Future<Map<String, dynamic>> Function(
    WireSent request,
    Future<Map<String, dynamic>> Function() respond,
  )?
  deliverResponse;

  final sentMutations = <WireSent>[];

  /// The viewer's own people without an account, id → name.
  final phantoms = <String, String>{};

  /// People without an account that someone else shared, id → name.
  final foreignPhantoms = <String, String>{};

  /// Rows of `beaconPendingForwards`, see [forwardedToPhantom].
  final _phantomForwards = <Map<String, dynamic>>[];

  /// People without an account whose link the server refuses to make.
  final failingPhantoms = <String>{};

  /// Every request the page sent.
  final sent = <WireSent>[];

  void Function(WireSent request, String document)? onOperation;

  /// Operation name → GraphQL error.
  final errors = <String, Map<String, dynamic>>{};

  /// Operation name → the response waits until this completes.
  final holds = <String, Future<void>>{};

  /// Extra or overriding responses by operation name.
  final responses = <String, Map<String, dynamic>>{};

  late final ForwardCubit cubit;
  late final ForwardCase forwardCase;
  final effects = FakeUiEffectPort();
  late final TestRealtimeSyncPort realtime;
  late final FakeAppNavigator navigator;

  Iterable<WireSent> sentNamed(String operation) =>
      sent.where((r) => r.operationName == operation);

  /// Adds the viewer's own forward to [recipientId].
  void forwardedByMe(
    String recipientId, {
    DateTime? readAt,
    bool onward = false,
    String note = '',
  }) {
    involvement
        .putIfAbsent('forwardedToIds', () => [])
        .add(
          recipientId,
        );
    involvement.putIfAbsent('myForwardedRecipients', () => []).add({
      '__typename': 'v2_MyForwardedRecipient',
      'edgeId': 'E-$recipientId',
      'recipientId': recipientId,
      'note': note,
      'readAt': readAt?.toIso8601String(),
      'hasOnwardChild': onward,
      'recipientRejected': false,
    });
  }

  /// Adds a Request sent by [senderId] to someone without an account.
  void forwardedToPhantom(
    String id, {
    String? senderId,
    String state = 'pending',
  }) => _phantomForwards.add({
    '__typename': 'v2_PendingForward',
    'id': 'W-$id',
    'phantomId': id,
    'senderId': senderId ?? forwardViewer.id,
    'displayName': phantoms[id] ?? id,
    'state': state,
    'isAccount': false,
    'mergeId': null,
  });

  Map<String, dynamic> _sendToPhantom(WireSent request) {
    final id = request.variables['phantomId'] as String;
    forwardedToPhantom(id);
    return {
      '__typename': 'mutation_root',
      'beaconForwardToPhantom': forwardPhantomLink(id),
    };
  }

  Map<String, dynamic> _createPhantom(WireSent request) {
    final name = request.variables['name'] as String;
    phantoms[createdPhantomId] = name;
    afterPhantomCreate?.call(createdPhantomId, name);
    return {'__typename': 'mutation_root', 'phantomCreate': createdPhantomId};
  }

  Future<Map<String, dynamic>> respond(WireSent request) async {
    final name = request.operationName;
    if (responses[name] case final response?) return response;
    return switch (name) {
      'ForwardCandidatesFetch' => {
        '__typename': 'query_root',
        'forwardCandidates': people,
      },
      'BeaconInvolvementData' => {
        '__typename': 'query_root',
        'beaconInvolvement': {
          '__typename': 'v2_BeaconInvolvement',
          for (final field in const [
            'forwardedToIds',
            'helpOfferedIds',
            'withdrawnIds',
            'rejectedIds',
            'watchingIds',
            'onwardForwarderIds',
            'declinedOfferIds',
            'myForwardedRecipients',
          ])
            field: involvement[field] ?? const <Object>[],
        },
      },
      'BeaconFetchById' => {
        '__typename': 'query_root',
        'beacon_by_pk': {
          ...forwardTransparencyWireResponses['BeaconFetchById']!['beacon_by_pk']
              as Map<String, dynamic>,
          'viewer_can_forward': viewerCanForward,
          if (servesPost) ...{
            'kind': 1,
            'title': '',
            'description': 'A Post to share',
            'post_root_message_id': 'Mpostroot001',
            'expires_at': DateTime.now()
                .toUtc()
                .add(const Duration(days: 1))
                .toIso8601String(),
          },
          if (authoredByViewer)
            'author': {
              ...(forwardTransparencyWireResponses['BeaconFetchById']!['beacon_by_pk']
                      as Map<String, dynamic>)['author']
                  as Map<String, dynamic>,
              'id': forwardViewer.id,
            },
          if (suggested.isNotEmpty) 'lineage_parent_beacon_id': 'Bparent000001',
        },
      },
      'BeaconLineageForwardSuggestions' => {
        '__typename': 'query_root',
        'beaconLineageForwardSuggestions': {
          '__typename': 'v2_BeaconLineageForwardSuggestions',
          'sourceBeaconId': 'Bparent000001',
          'rootBeaconId': 'Bparent000001',
          'suggestedNote': '',
          'suggestions': [
            for (final id in suggested)
              {
                '__typename': 'v2_LineageForwardSuggestion',
                'userId': id,
                'group': 'involved',
                'reasonCode': 'lineageReasonHelpedBefore',
                'reasonArg': null,
                'autoSelect': false,
              },
          ],
        },
      },
      'BeaconForwardGraph' => {
        '__typename': 'query_root',
        'beaconForwardGraph': {
          '__typename': 'v2_ForwardGraphResult',
          'beaconId': forwardRequestId,
          'authorId': 'Uauthor000001',
          'viewerId': forwardViewer.id,
          'helpOffererIds': <String>[],
          'edges': edges,
        },
      },
      'ForwardInboundSources' => {
        '__typename': 'query_root',
        'beaconEligibleInboundForwards': <Object>[],
      },
      'ForwardBeacon' => {
        '__typename': 'mutation_root',
        'beaconForward': {
          '__typename': 'v2_ForwardDeliveryResult',
          'batchId': 'Fbatch0000001',
          'deliveredRecipientIds': request.variables['recipientIds'],
          'availabilitySkippedRecipientIds': <String>[],
          'alreadyForwardedRecipientIds': <String>[],
          'blockedSkippedRecipientIds': <String>[],
        },
      },
      'ConstellationFieldFetch' => constellationFieldWire(
        now: DateTime.utc(2026, 12, 20),
        viewerId: forwardViewer.id,
        phantoms: [
          for (final MapEntry(key: id, value: name) in {
            ...phantoms,
            ...foreignPhantoms,
          }.entries)
            {
              ...constellationPhantomWire(
                id,
                name,
                now: DateTime.utc(2026, 12, 20),
              ),
              'ownerId': phantoms.containsKey(id)
                  ? forwardViewer.id
                  : 'Uother0000001',
            },
        ],
      ),
      'ForwardReasonsFetch' => {
        '__typename': 'query_root',
        'forwardReasonsByBeacon': <Object>[],
        'beaconPendingForwards': List.of(_phantomForwards),
      },
      'PhantomCreate' => _createPhantom(request),
      'InvitationTtl' => {
        '__typename': 'query_root',
        'invitationTtlHours': 168,
      },
      'ForwardRequestToPlaceholder' => _sendToPhantom(request),
      'InvitationCreate' => {
        '__typename': 'mutation_root',
        'invitationCreate': {
          '__typename': 'v2_Invitation',
          'id': 'Iinvite000001',
          'beacon_id': forwardRequestId,
          'invited_id': null,
          'addressee_name': request.variables['addresseeName'],
          'created_at': '2026-10-20T12:00:00Z',
          'updated_at': '2026-10-20T12:00:00Z',
        },
      },
      'PersonTags' => {
        '__typename': 'query_root',
        'personTags': [
          for (final (i, tag) in tags.keys.indexed)
            {
              ...personTagWireFixture(id: 'T-$tag', name: tag, ord: i + 1),
              'count': tags[tag]!.length,
              'color': i,
            },
        ],
      },
      'PersonTagMemberships' => {
        '__typename': 'query_root',
        'personTagMemberships': [
          for (final MapEntry(key: tag, value: ids) in tags.entries)
            {
              '__typename': 'v2_PersonTagMembership',
              'tagId': 'T-$tag',
              'personIds': ids,
              'inherited': <Object>[],
            },
        ],
      },
      'PersonAutoTags' => {
        '__typename': 'query_root',
        'personAutoTags': <Object>[],
      },
      _ =>
        forwardTransparencyWireResponses[name] ?? {'__typename': 'query_root'},
    };
  }

  /// Opens the Forward page and runs [body] on it.
  Future<void> run(
    WidgetTester tester,
    Future<void> Function() body, {
    Size size = kPhoneSurface,
    Locale locale = const Locale('ru'),
    double textScale = 1,
    Set<String> initialTagIds = const {},
    bool preselectLineage = false,
    bool withCandidateDetails = false,
    ThemeData? theme,
  }) async {
    // The view, not the surface: MediaQuery must see the phone too.
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    navigator = registerFakeAppNavigator();
    await withRemoteWire(
      const {},
      sent,
      (remote) async {
        final sync = buildTestRealtimeSync();
        realtime = sync.port;
        final beacons = BeaconRepository(remote, realtime);
        final forwards = ForwardRepository(remote, beacons, realtime);
        final peopleTags = PeopleTagsCase(
          PeopleTagsRepository(remote),
          sync.case_,
          env: const Env(),
          logger: Logger('ForwardScreenWire'),
        );
        final invitations = InvitationRepository(remote);
        GetIt.I
          ..registerSingleton<InvitationRepository>(invitations)
          ..registerSingleton<PeopleTagsCase>(peopleTags)
          ..registerSingleton<ConstellationRepositoryPort>(
            ConstellationRepository(remote),
          )
          ..registerSingleton<PhantomRepositoryPort>(PhantomRepository(remote))
          ..registerSingleton<LoadForwardCandidateContextCase>(
            LoadForwardCandidateContextCase(
              ForwardCandidateContextRepository(remote),
            ),
          );
        addTearDown(() async {
          await GetIt.I.unregister<LoadForwardCandidateContextCase>();
          await GetIt.I.unregister<InvitationRepository>();
          await GetIt.I.unregister<ConstellationRepositoryPort>();
          await GetIt.I.unregister<PhantomRepositoryPort>();
          await invitations.dispose();
          await GetIt.I.unregister<PeopleTagsCase>();
          await peopleTags.dispose();
          await forwards.dispose();
          await beacons.dispose();
          await realtime.dispose();
        });
        ProfileRepository? profiles;
        if (withCandidateDetails) {
          profiles = ProfileRepository(remote);
          addTearDown(profiles.dispose);
        }
        forwardCase = buildTestForwardCase(
          forwards,
          currentAccountId: () => accountId,
          profiles: profiles,
          postBudPort: withCandidateDetails ? PostBudRepository(remote) : null,
        );
        cubit = ForwardCubit(
          preselectLineageSuggestions: preselectLineage,
          beaconId: forwardRequestId,
          forwardCase: forwardCase,
          effects: effects,
          checkForwardPermission: true,
          initialTagIds: initialTagIds,
        );
        addTearDown(cubit.close);
        await pumpForwardTransparencyPage(
          tester,
          cubit: cubit,
          locale: locale,
          theme: theme,
          feedback: servesPost ? effects : null,
        );
        await body();
      },
      onOperation: (request, document) {
        if (document.trimLeft().startsWith('mutation ')) {
          sentMutations.add(request);
        }
        onOperation?.call(request, document);
      },
      errorFor: (request) =>
          failingPhantoms.contains(request.variables['phantomId'])
          ? const {'message': 'phantom'}
          : errors[request.operationName],
      responseFor: (request) async {
        await holds[request.operationName];
        return deliverResponse?.call(request, () => respond(request)) ??
            respond(request);
      },
      sessionSubject: forwardViewer.id,
      deferClose: addTearDown,
    );
  }
}

/// The recipient list itself, not a text field or menu that scrolls too.
final forwardList = find
    .descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Scrollable),
    )
    .first;

/// Scrolls the lazy list until [target] can be tapped.
Future<void> revealInForwardList(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(target, 100, scrollable: forwardList);
  await tester.pumpAndSettle();
}

/// Returns to the leading rows after a test has scrolled into the list.
Future<void> rewindForwardList(WidgetTester tester) async {
  final position = tester.state<ScrollableState>(forwardList).position;
  position.jumpTo(position.minScrollExtent);
  await tester.pumpAndSettle();
}

/// Everyone the list holds, top to bottom, wherever it is scrolled to.
Future<List<String>> forwardListed(WidgetTester tester) async {
  final position = tester.state<ScrollableState>(forwardList).position;
  final start = position.pixels;
  final ids = <String>{};
  position.jumpTo(0);
  while (true) {
    await tester.pumpAndSettle();
    ids.addAll([
      for (final row in tester.widgetList<ForwardRecipientRow>(
        find.byType(ForwardRecipientRow),
      ))
        row.candidate.id,
    ]);
    if (position.pixels >= position.maxScrollExtent) break;
    position.jumpTo(
      (position.pixels + 200).clamp(0, position.maxScrollExtent),
    );
  }
  position.jumpTo(start);
  await tester.pumpAndSettle();
  return ids.toList();
}

Finder forwardRow(String id) =>
    find.byKey(TestIds.key(TestIds.forwardRecipient(id)));

Finder forwardCheckbox(String id) =>
    find.byKey(TestIds.key(TestIds.forwardRecipientCheckbox(id)));
