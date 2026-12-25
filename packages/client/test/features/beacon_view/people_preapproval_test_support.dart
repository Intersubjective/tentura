import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/features/beacon_view/ui/widget/unified_forward_row.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/forward_edge.dart';
import 'package:tentura/features/forward/domain/entity/placeholder_forward.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../support/people_tags_widget_harness.dart';
import '../../support/popup_menu_geometry.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_threads/support/room_body_harness.dart';
import '../forward/support/forward_preapproval_test_support.dart';
import '../forward/support/preapproval_graph_fixture.dart';
import 'beacon_view_case_test_support.dart';

const approvedEdgeId = 'E000000000001';
const plainEdgeId = 'E000000000002';
const revokedEdgeId = 'E000000000003';
const approvedMember = preapprovalViewer;
const plainMember = Profile(id: 'U000000000005', displayName: 'Нина');
const _revokedRecipient = Profile(id: 'U000000000006', displayName: 'Олег');

enum ShareApproval { none, live, consumed, revoked }

// The spec gives verbatim checkbox copy only. Pin the proposed translations
// for the marker and action here until their localization keys are added.
Finder approvalMarker(Finder row, Locale locale) => find.descendant(
  of: row,
  matching: _exactLabel(
    locale.languageCode == 'ru' ? 'Предварительно одобрено' : 'Pre-approved',
  ),
);

Finder revokeApproval(Locale locale) => _exactLabel(
  locale.languageCode == 'ru'
      ? 'Отозвать предварительное одобрение'
      : 'Revoke pre-approval',
);

Finder _exactLabel(String label) => find.byWidgetPredicate(
  (widget) => switch (widget) {
    Text() => (widget.data ?? widget.textSpan?.toPlainText()) == label,
    Tooltip() => (widget.message ?? widget.richMessage?.toPlainText()) == label,
    _ => false,
  },
  description: 'text or tooltip "$label"',
);

Future<void> openShareActionsIfPresent(WidgetTester tester, Finder row) async {
  final menu = find.descendant(
    of: row,
    matching: overflowMenuButton,
  );
  if (menu.evaluate().isEmpty) return;
  expect(menu, findsOneWidget);
  await tester.ensureVisible(menu);
  await tester.pump();
  await tester.tap(menu);
  await tester.pumpAndSettle();
}

Finder shareRow(String edgeId, {bool inbound = false}) =>
    find.byWidgetPredicate(
      (w) =>
          w is UnifiedForwardRow &&
          (inbound
              ? w.inboundSender?.id == preapprovalAuthor.id
              : w.outboundEdge?.id == edgeId),
    );

Finder memberRow(Profile profile) => find.byWidgetPredicate(
  (w) => w is HelpOfferTile && w.helpOffer.user.id == profile.id,
);

ForwardEdge shareEdge(String id, Profile recipient, ShareApproval approval) =>
    ForwardEdge(
      id: id,
      beaconId: preapprovalRequestId,
      createdAt: DateTime.parse(approvedOnWire),
      sender: preapprovalAuthor,
      recipient: recipient,
      preapprovedAt: approval == ShareApproval.none
          ? null
          : DateTime.parse(approvedOnWire),
      preapprovalConsumedAt: approval == ShareApproval.consumed
          ? DateTime.parse(consumedOnWire)
          : null,
      preapprovalRevokedAt: approval == ShareApproval.revoked
          ? DateTime.parse(revokedOnWire)
          : null,
    );

Future<void> withApprovalPeople(
  WidgetTester tester,
  Future<void> Function(List<Object?> revokedIds) body, {
  ShareApproval approval = ShareApproval.live,
  Profile viewer = preapprovalAuthor,
  Locale locale = const Locale('en'),
  bool includeMembers = false,
  bool includeRevokedShare = false,
}) async {
  final sent = <WireSent>[];
  final paths = <String>[];
  final revokedIds = <Object?>[];
  var current = approval;
  final realtime = buildTestRealtimeSync();
  addTearDown(realtime.port.dispose);
  final authorView = viewer.id == preapprovalAuthor.id;
  List<(String, Profile, ShareApproval)> shares() => [
    (approvedEdgeId, approvedMember, current),
    if (authorView) (plainEdgeId, plainMember, ShareApproval.none),
    if (authorView && includeRevokedShare)
      (revokedEdgeId, _revokedRecipient, ShareApproval.revoked),
  ];
  final beacon = TrackingBeaconRepository()
    ..fetchAdmittedHelpersHandler = ((_) async =>
        includeMembers ? [approvedMember, plainMember] : [])
    ..fetchByIdHandler = ((_) async => Beacon.empty.copyWith(
      id: preapprovalRequestId,
      title: 'Встреча',
      author: preapprovalAuthor,
      status: BeaconStatus.open,
      accessLevel: authorView
          ? BeaconAccessLevel.author
          : BeaconAccessLevel.member,
      accessReasons: authorView
          ? BeaconAccessReason.author.bit
          : BeaconAccessReason.admitted.bit | BeaconAccessReason.forwarded.bit,
    ));
  addTearDown(beacon.dispose);
  await withRemoteWire(
    const {},
    sent,
    (remote) async {
      final repo = _PeopleForwardRepository(
        remote,
        beacon,
        realtime.port,
        () => [
          for (final (id, recipient, _) in shares())
            shareEdge(id, recipient, ShareApproval.none),
        ],
      );
      addTearDown(repo.dispose);
      final cubit = BeaconViewCubit(
        id: preapprovalRequestId,
        myProfile: viewer,
        beaconViewCase: buildTestBeaconViewCase(
          beaconRepo: beacon,
          forward: repo,
          realtimeSyncCase: realtime.case_,
        ),
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      await tester.pumpPeopleTagsWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: TenturaTheme.light(),
          home: MultiBlocProvider(
            providers: [
              BlocProvider<ProfileCubit>.value(
                value: RoomBodyHarnessProfileCubit(viewer),
              ),
              BlocProvider<ScreenCubit>(create: (_) => ScreenCubit.local()),
              BlocProvider.value(value: cubit),
            ],
            child: Scaffold(
              body: BlocBuilder<BeaconViewCubit, BeaconViewState>(
                builder: (_, state) => BeaconPeopleSurface(
                  beaconViewCubit: cubit,
                  beaconState: state,
                  focusUserId: null,
                  peopleTabAttentionActive: false,
                  postBuddingEnabled: false,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(cubit.state.beaconContextLoaded, isTrue);
      final label = RegExp.escape(lookupL10n(locale).labelForwards);
      final forwards = find.textContaining(
        RegExp('^$label(?: \\([0-9]+\\))?\$'),
      );
      expect(forwards, findsOneWidget);
      // People sections open by default; tapping the header would fold it.
      await tester.ensureVisible(forwards);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(shareRow(approvedEdgeId, inbound: !authorView), findsOneWidget);
      await body(revokedIds);
      expect(tester.takeException(), isNull);
    },
    responseFor: (request) async =>
        request.operationName == 'BeaconForwardGraph'
        ? graphOnWire(
            beaconId: preapprovalRequestId,
            authorId: preapprovalAuthor.id,
            viewerId: viewer.id,
            edges: [
              // The legacy trail carries no approval fields. The graph
              // returns dates only to the author; recipients get a mark bit.
              for (final (id, recipient, status) in shares())
                graphEdgeOnWire(
                  id: id,
                  beaconId: preapprovalRequestId,
                  authorId: preapprovalAuthor.id,
                  recipientId: recipient.id,
                  preapprovedAt: authorView && status != ShareApproval.none
                      ? approvedOnWire
                      : null,
                  preapprovalConsumedAt:
                      authorView && status == ShareApproval.consumed
                      ? consumedOnWire
                      : null,
                  preapprovalRevokedAt:
                      authorView && status == ShareApproval.revoked
                      ? revokedOnWire
                      : null,
                  recipientPreapproved: !authorView && viewer.id == recipient.id
                      ? status == ShareApproval.live ||
                            status == ShareApproval.consumed
                      : null,
                ),
            ],
          )
        : {'beaconForwardPreapprovalRevoke': true},
    requestPaths: paths,
    selectResponse: (query, data) {
      if (data.containsKey('beaconForwardGraph')) {
        return selectGraphEdgeFields(query, data);
      }
      final operation = parseString(
        query,
      ).definitions.whereType<OperationDefinitionNode>().single;
      expect(operation.type, OperationType.mutation);
      final field = operation.selectionSet.selections
          .whereType<FieldNode>()
          .singleWhere((field) => field.name.value != '__typename');
      expect(field.name.value, 'beaconForwardPreapprovalRevoke');
      expect(paths.last, kPathGraphQLEndpointV2);
      final argument = field.arguments
          .singleWhere((arg) => arg.name.value == 'id')
          .value;
      final id = switch (argument) {
        VariableNode(:final name) => sent.last.variables[name.value],
        StringValueNode(:final value) => value,
        _ => null,
      };
      revokedIds.add(id);
      if (id == approvedEdgeId) current = ShareApproval.revoked;
      return selectGraphEdgeFields(query, data);
    },
  );
}

// Keep the unrelated trail and involvement reads small; the graph and the
// revoke command still go through Ferry and the real ForwardRepository.
class _PeopleForwardRepository extends ForwardRepository {
  _PeopleForwardRepository(
    super.remoteApiService,
    super.beaconRepository,
    super.realtime,
    this.readEdges,
  );

  final List<ForwardEdge> Function() readEdges;

  @override
  Future<List<ForwardEdge>> fetchEdges({required String beaconId}) async =>
      readEdges();

  @override
  Future<ForwardTrailDetails> fetchTrailDetails({
    required String beaconId,
    required bool includePlaceholders,
  }) async => (
    reasonsByEdge: const <String, List<String>>{},
    placeholders: const <PlaceholderForward>[],
  );

  @override
  Future<BeaconInvolvementData> fetchInvolvementForBeacon(
    Beacon beacon,
  ) async => (
    beacon: beacon,
    forwardedToIds: const <String>{},
    helpOfferedIds: const <String>{},
    withdrawnIds: const <String>{},
    declinedOfferIds: const <String>{},
    rejectedIds: const <String>{},
    watchingIds: const <String>{},
    onwardForwarderIds: const <String>{},
    myForwardedRecipientNotes: const <String, String>{},
    myForwardedRecipientEdgeIds: const <String, String>{},
    myForwardedRecipientReadAts: const <String, DateTime?>{},
    myForwardedRecipientHasOnwardChild: const <String, bool>{},
    myForwardedRecipientRejected: const <String, bool>{},
  );
}
