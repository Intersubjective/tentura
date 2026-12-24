import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/graph/data/repository/forwards_graph_repository.dart';
import 'package:tentura/features/graph/domain/entity/forwards_recipient_marker.dart';
import 'package:tentura/features/graph/domain/entity/graph_edge_colors.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/bloc/graph_cubit.dart';
import 'package:tentura/features/graph/ui/widget/graph_body.dart';
import 'package:tentura/features/graph/ui/widget/graph_node_widget.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../../support/typography_expectations.dart';

const _viewerId = 'Uviewer000001';
const _viewer = Profile(id: _viewerId, displayName: 'Анна');
const _beaconId = 'Brequest00001';
const _edgeId = 'Fforward00001';
const _wireGhostId = 'Ufg:${_edgeId}_r';
const _markerKey = ValueKey<String>('forwards_graph.marker.V');
const _anonymousCountKey = ValueKey<String>('forwards_graph.anon.4');
const _edgeTolerance = 2.5;

class _ViewerProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(profile: _viewer);

  @override
  Stream<ProfileState> get stream => const Stream.empty();
}

class _UnusedBeaconRepository extends Fake implements BeaconRepository {}

class _ViewerProfiles extends Fake implements ProfileRepositoryPort {
  @override
  Future<Profile> fetchById(String id) async {
    expect(id, _viewer.id);
    return _viewer;
  }
}

Future<void> _pumpGraph(
  WidgetTester tester, {
  required Widget child,
  required TextDirection direction,
  bool phone = false,
}) async {
  if (phone) await usePhoneSurface(tester);
  await tester.pumpWidget(
    MaterialApp(
      locale: Locale(phone ? 'ru' : 'en'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(phone ? 1.3 : 1),
        ),
        child: Directionality(textDirection: direction, child: child!),
      ),
      home: BlocProvider<ProfileCubit>.value(
        value: _ViewerProfileCubit(),
        child: Scaffold(body: Center(child: child)),
      ),
    ),
  );
  await tester.pump();
}

double _start(Rect rect, TextDirection direction) =>
    direction == TextDirection.ltr ? rect.left : rect.right;

double _end(Rect rect, TextDirection direction) =>
    direction == TextDirection.ltr ? rect.right : rect.left;

Matcher _bottomStartOf(Rect node, TextDirection direction, double tolerance) =>
    isA<Rect>()
        .having(
          (rect) => rect.bottom,
          'bottom',
          closeTo(node.bottom, tolerance),
        )
        .having(
          (rect) => _start(rect, direction),
          'start',
          closeTo(_start(node, direction), tolerance),
        );

Finder _inside(Finder node, Finder child) =>
    find.descendant(of: node, matching: child);

Rect _labelInk(WidgetTester tester, Finder label) {
  final paragraph = tester.renderObject<RenderParagraph>(label);
  final box = paragraph
      .getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 1))
      .single
      .toRect();
  return Rect.fromPoints(
    paragraph.localToGlobal(box.topLeft),
    paragraph.localToGlobal(box.bottomRight),
  );
}

// PositionedDirectional builds a Positioned internally. Check the stack's
// declared child for the overlay so the generated Positioned is allowed.
Widget? _overlayPosition(Finder overlay) {
  final element = overlay.evaluate().single;
  Widget? position;
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is Stack) {
      return false;
    }
    if (widget is Positioned || widget is PositionedDirectional) {
      position = widget;
    }
    return true;
  });
  return position;
}

const _forwardGraphResponse = {
  '__typename': 'query_root',
  'beaconForwardGraph': {
    '__typename': 'v2_ForwardGraphResult',
    'beaconId': _beaconId,
    'authorId': _viewerId,
    'viewerId': null,
    'helpOffererIds': <String>[],
    'edges': [
      {
        '__typename': 'v2_ForwardGraphEdge',
        'id': _edgeId,
        'beaconId': _beaconId,
        'senderId': _viewerId,
        'recipientId': 'Uhidden000001',
        'parentEdgeId': null,
        'batchId': null,
        'createdAt': '2026-12-05T12:00:00Z',
        'readAt': null,
        'declinedInvite': false,
        'forwardedOn': false,
        'offerStatus': 'none',
        'sender': {
          '__typename': 'v2_HelpPathNode',
          'userId': _viewerId,
          'displayName': 'Анна',
          'anonymousCount': 0,
        },
        'recipient': {
          '__typename': 'v2_HelpPathNode',
          'userId': null,
          'displayName': null,
          'anonymousCount': 1,
        },
      },
    ],
  },
};
void main() {
  setUpAll(loadBundledBodyFont);
  for (final direction in TextDirection.values) {
    final phone = direction == TextDirection.ltr;
    testWidgets(
      'forwarded-on, hidden-neighbour and recipient badges have separate slots '
      'in ${direction.name}${phone ? ' on a Russian phone at 1.3× text scale' : ''}',
      (tester) async {
        await _pumpGraph(
          tester,
          direction: direction,
          phone: phone,
          child: const GraphNodeWidget(
            nodeDetails: UserNode(
              user: Profile(id: 'Urecipient', displayName: 'Борис'),
              forwardsRecipientMarker: ForwardsRecipientMarker.helped,
              forwardsShowForwardedOn: true,
            ),
            hiddenNeighborCount: 3,
          ),
        );

        expect(tester.takeException(), isNull);
        final node = tester.getRect(find.byType(GraphNodeWidget));
        final forwardedOn = find.byIcon(Icons.forward);
        final badge = find.byType(TenturaCountBadge);
        final marker = find.byKey(_markerKey);
        expect(forwardedOn, findsOneWidget);
        expect(badge, findsOneWidget);
        expect(_inside(badge, find.text('3')), findsOneWidget);
        expect(marker, findsOneWidget);
        expect(tester.widget<Text>(marker).data, 'V');

        final forwardRect = tester.getRect(forwardedOn);
        final countRect = tester.getRect(badge);
        // The text box can span the node. Only the painted label can collide.
        final labelRect = _labelInk(tester, marker);
        expect(labelRect.center.dx, closeTo(node.center.dx, 0.5));
        expect(labelRect.top, lessThanOrEqualTo(node.bottom + _edgeTolerance));
        expect(
          labelRect.bottom,
          greaterThanOrEqualTo(node.bottom - _edgeTolerance),
        );

        expect(
          {
            'forwarded-on top': forwardRect.top,
            'forwarded-on end': _end(forwardRect, direction),
            'hidden count': countRect,
            'forwarded-on intersects count': forwardRect.overlaps(countRect),
            'forwarded-on intersects label': forwardRect.overlaps(labelRect),
            'count intersects label': countRect.overlaps(labelRect),
            'overlay positions': [
              _overlayPosition(forwardedOn),
              _overlayPosition(badge),
              _overlayPosition(marker),
            ],
          },
          {
            'forwarded-on top': closeTo(node.top, _edgeTolerance),
            'forwarded-on end': closeTo(_end(node, direction), _edgeTolerance),
            'hidden count': _bottomStartOf(node, direction, _edgeTolerance),
            'forwarded-on intersects count': false,
            'forwarded-on intersects label': false,
            'count intersects label': false,
            'overlay positions': everyElement(isA<PositionedDirectional>()),
          },
        );
      },
    );

    testWidgets(
      'anonymous group displays its own count at bottom-start in ${direction.name}',
      (tester) async {
        await _pumpGraph(
          tester,
          direction: direction,
          child: const GraphNodeWidget(
            nodeDetails: UserNode(
              user: Profile(id: 'Ufg:anonymous_s'),
              anonymousForwardCount: 4,
            ),
            hiddenNeighborCount: 2,
          ),
        );

        final node = tester.getRect(find.byType(GraphNodeWidget));
        final anonymousBadge = find.byKey(_anonymousCountKey);
        expect(anonymousBadge, findsOneWidget);
        expect(_inside(anonymousBadge, find.text('4')), findsOneWidget);
        expect(
          {
            'badge count': find.byType(TenturaCountBadge).evaluate().length,
            'hidden count': find.text('2').evaluate().length,
            'group icon': find.byIcon(Icons.group_outlined).evaluate().length,
            'hidden eye icon': find
                .byIcon(Icons.visibility_off_outlined)
                .evaluate()
                .length,
            'solid hidden eye icon': find
                .byIcon(Icons.visibility_off)
                .evaluate()
                .length,
            'anonymous count rect': tester.getRect(anonymousBadge),
            'anonymous count position': _overlayPosition(anonymousBadge),
          },
          {
            'badge count': 1,
            'hidden count': 0,
            'group icon': 1,
            'hidden eye icon': 0,
            'solid hidden eye icon': 0,
            'anonymous count rect': _bottomStartOf(
              node,
              direction,
              _edgeTolerance,
            ),
            'anonymous count position': isA<PositionedDirectional>(),
          },
        );
      },
    );
  }

  testWidgets(
    'a forwards graph response renders the anonymous group and count',
    (
      tester,
    ) async {
      final sent = <WireSent>[];
      GraphCubit? graph;
      await tester.runAsync(() async {
        final sync = TestRealtimeSyncPort();
        try {
          await withRemoteWire(
            {'BeaconForwardGraph': _forwardGraphResponse},
            sent,
            (remote) async {
              final beacons = _UnusedBeaconRepository();
              final forwards = ForwardRepository(remote, beacons, sync);
              try {
                final cubit = graph = GraphCubit(
                  me: _viewer,
                  edgeColors: const GraphEdgeColors(
                    negative: Colors.red,
                    ego: Colors.orange,
                    neutral: Colors.blue,
                    target: Colors.green,
                  ),
                  forwardsGraphBeaconId: _beaconId,
                  graphSourceRepository: ForwardsGraphRepository(forwards),
                  beaconRepository: beacons,
                  profileRepository: _ViewerProfiles(),
                  effects: FakeUiEffectPort(),
                );
                await cubit.stream
                    .firstWhere((state) => !state.isLoading)
                    .timeout(const Duration(seconds: 5));
              } finally {
                await forwards.dispose();
              }
            },
          );
        } finally {
          await sync.dispose();
        }
      });
      final cubit = graph!;
      addTearDown(cubit.close);
      expect(tester.takeException(), isNull);
      expect(sent, hasLength(1));
      expect(sent.single.operationName, 'BeaconForwardGraph');
      expect(sent.single.variables, {'id': _beaconId});

      await _pumpGraph(
        tester,
        direction: TextDirection.ltr,
        child: BlocProvider<GraphCubit>.value(
          value: cubit,
          child: GraphBody(legendExpanded: false, onToggleLegend: () {}),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 400));

      final ghost = find.byKey(TestIds.key(TestIds.graphNode(_wireGhostId)));
      expect(ghost, findsOneWidget);
      final badge = _inside(
        ghost,
        find.byKey(const ValueKey<String>('forwards_graph.anon.1')),
      );
      expect(badge, findsOneWidget);
      expect(_inside(badge, find.text('1')), findsOneWidget);
      final nodeRect = tester.getRect(ghost);
      final tolerance =
          _edgeTolerance *
          nodeRect.width /
          tester.widget<GraphNodeWidget>(ghost).nodeDetails.size;
      expect(
        {
          'group icon': _inside(
            ghost,
            find.byIcon(Icons.group_outlined),
          ).evaluate().length,
          'anonymous count rect': tester.getRect(badge),
        },
        {
          'group icon': 1,
          'anonymous count rect': _bottomStartOf(
            nodeRect,
            TextDirection.ltr,
            tolerance,
          ),
        },
      );
    },
  );
}
