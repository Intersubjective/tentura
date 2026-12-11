@TestOn('vm')
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/constellation_trust_badge.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/util/constellation_presentation_frame.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_field_unread_glow_layer.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_node_ring_layer.dart';
import 'package:tentura/features/graph/ui/widget/graph_legend_mode.dart';
import 'package:tentura/features/graph/ui/widget/graph_legend_panel.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';
import '../../support/typography_expectations.dart';

const _peerId = 'ada';
const _peerGraphId = 'fp:ada';
const _requestId = 'ladder';
const _requestGraphId = 'fr:ladder';
const _ringsKey = ValueKey('constellation.nodeRings');
const _unreadKey = ValueKey('constellation.fieldUnreadGlow');
const _overviewScale = 0.4;
final _loadedAt = DateTime.utc(2026, 12, 5);

({IconData icon, Color color}) _style(
  ConstellationTrustBadge badge,
  ColorScheme scheme, {
  required bool rtl,
}) {
  final style = constellationTrustBadgeStyle(badge, scheme, rtl: rtl);
  return (icon: style.icon, color: style.color);
}

Map<String, dynamic> _contactOnlyResponse() {
  final response = constellationFieldWire(
    now: _loadedAt,
    viewerId: kRefEgo.id,
    phantoms: const [],
    contacts: const {_peerId: 'Ada'},
  );
  final field = response['constellationField'] as Map<String, dynamic>;
  final peers = field['peers'] as List<Map<String, dynamic>>;
  peers.single
    ..['contactOnly'] = true
    ..['presence'] = 'contactOnly'
    ..['visible'] = false;
  return response;
}

ConstellationField _field({
  String? pinState,
  bool pinned = false,
  bool withRequest = false,
}) {
  final isPinned = pinned || pinState != null;
  final person = ConstellationPerson(
    id: _peerId,
    displayName: 'Ada',
    isNew: withRequest,
    pinState: pinState,
  );
  const request = ConstellationRequest(
    id: _requestId,
    authorId: 'ego',
    title: 'Need a ladder',
    status: 0,
    isMine: true,
    hasUnread: true,
  );
  ConstellationAnchor anchor(ConstellationAnchorTarget target, double x) =>
      ConstellationAnchor(
        target: target,
        position: ConstellationAnchorPosition(
          xUnits: x,
          yUnits: 1,
          coordinateSpaceVersion: 1,
        ),
        revision: ConstellationAnchorRevision.zero,
        placedAt: _loadedAt,
      );
  return ConstellationField(
    loadedAt: _loadedAt,
    context: '',
    peers: [person],
    edges: const [
      ConstellationTrustEdgeEntity(src: 'ego', dst: _peerId, tier: 1),
    ],
    directContactIds: const [_peerId],
    requests: [if (withRequest) request],
    anchorProjection: ConstellationAnchorProjection(
      revision: ConstellationAnchorRevision.zero,
      anchors: [
        if (isPinned) anchor(ConstellationAnchorTarget.person(_peerId), 2),
        if (withRequest)
          anchor(ConstellationAnchorTarget.beacon(_requestId), -2),
      ],
      pinnedPeers: [if (isPinned) person],
      pinnedRequests: [if (withRequest) request],
      supportPeers: const [],
      supportEdges: const [],
      serverFilteredBeaconIds: const [],
      serverFilteredBeaconCount: 0,
    ),
  );
}

ConstellationField _contactOnlyField() => _field().copyWith(
  peers: const [
    ConstellationPerson(
      id: _peerId,
      displayName: 'Ada',
      visible: false,
      contactOnly: true,
    ),
  ],
);

Future<void> _zoomTo(
  WidgetTester tester,
  ConstellationCubit cubit,
  double scale,
) async {
  final camera = cubit.graphController;
  camera.zoomBy(scale / camera.cameraScale);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  expect(camera.cameraScale, closeTo(scale, 0.0001));
}

ConstellationNodeRingPainter _rings(WidgetTester tester) =>
    tester.widget<CustomPaint>(find.byKey(_ringsKey)).painter!
        as ConstellationNodeRingPainter;

typedef _Circle = ({
  Offset center,
  double radius,
  Color color,
  PaintingStyle style,
  double strokeWidth,
});

List<_Circle> _circles(WidgetTester tester, Finder layer) {
  final canvas = TestRecordingCanvas();
  tester
      .widget<CustomPaint>(layer)
      .painter!
      .paint(canvas, tester.getSize(layer));
  return [
    for (final entry in canvas.invocations)
      if (entry.invocation.memberName == #drawCircle)
        (
          center: entry.invocation.positionalArguments[0] as Offset,
          radius: entry.invocation.positionalArguments[1] as double,
          color: (entry.invocation.positionalArguments[2] as Paint).color,
          style: (entry.invocation.positionalArguments[2] as Paint).style,
          strokeWidth:
              (entry.invocation.positionalArguments[2] as Paint).strokeWidth,
        ),
  ];
}

Rect _globalRect(WidgetTester tester, Finder layer, Rect local) {
  final box = tester.renderObject<RenderBox>(layer);
  return MatrixUtils.transformRect(box.getTransformTo(null), local);
}

Rect _circleBounds(WidgetTester tester, Finder layer, _Circle circle) =>
    _globalRect(
      tester,
      layer,
      Rect.fromCircle(center: circle.center, radius: circle.radius),
    );

bool _rimClearsRect(Rect outer, Rect inner, Rect dot) {
  // The bounding box of a ring includes its unpainted centre. Compare the
  // distance range covered by the dot's rectangle with the painted stroke.
  final center = outer.center;
  final nearest = Offset(
    center.dx.clamp(dot.left, dot.right),
    center.dy.clamp(dot.top, dot.bottom),
  );
  final farthest = Offset(
    math.max((center.dx - dot.left).abs(), (center.dx - dot.right).abs()),
    math.max((center.dy - dot.top).abs(), (center.dy - dot.bottom).abs()),
  );
  return (nearest - center).distance >= outer.width / 2 ||
      farthest.distance <= inner.width / 2;
}

const _visibilityGlyphs = [
  Icons.visibility,
  Icons.visibility_outlined,
  Icons.visibility_off,
  Icons.visibility_off_outlined,
];

Finder _visibilityIcons(Finder root) => find.descendant(
  of: root,
  matching: find.byWidgetPredicate(
    (widget) => widget is Icon && _visibilityGlyphs.contains(widget.icon),
  ),
);

Matcher _outsideVisibleField(Locale locale) => matches(
  RegExp(
    locale.languageCode == 'ru'
        ? '(не|вне|за пределами).{0,30}видим.{0,20}пол[ея]'
        : '(not|outside).{0,30}visible field',
    caseSensitive: false,
  ),
);

Matcher _contactOnlyCopy(Locale locale) => allOf(
  _outsideVisibleField(locale),
  matches(
    RegExp(
      locale.languageCode == 'ru' ? 'доверя' : 'you trust',
      caseSensitive: false,
    ),
  ),
);

void main() {
  setUpAll(loadBundledBodyFont);
  final scheme = TenturaTheme.light().colorScheme;
  for (final rtl in [false, true]) {
    test(
      'a direct contact outside the visible Field uses the outgoing arrow in ${rtl ? 'RTL' : 'LTR'}',
      () {
        expect(
          _style(ConstellationTrustBadge.contactOnly, scheme, rtl: rtl),
          _style(ConstellationTrustBadge.youTrust, scheme, rtl: rtl),
        );
      },
    );
  }

  test(
    'a direct contact outside the visible Field has the one-way overview rim',
    () {
      const body = Rect.fromLTWH(0, 0, 30, 30);
      final outgoing = constellationTrustRimOf(
        ConstellationTrustBadge.youTrust,
        body,
        scheme,
      );
      expect(outgoing, isNotNull);
      expect(
        constellationTrustRimOf(
          ConstellationTrustBadge.contactOnly,
          body,
          scheme,
        ),
        outgoing,
      );
    },
  );

  testWidgets('a contact-only person on the Field uses the outgoing arrow', (
    tester,
  ) async {
    final cubit = await loadReferenceCubit(field: _contactOnlyField());
    addTearDown(cubit.close);
    await pumpConstellationBody(tester, cubit, size: const Size(1200, 900));
    await _zoomTo(tester, cubit, 1);
    final painter = _rings(tester);
    expect(painter.frame.detail, ConstellationDetailLevel.close);
    expect(painter.frame.bodies, contains(_peerGraphId));
    expect(
      constellationTrustBadges(field: cubit.state.field!, viewerId: kRefEgo.id),
      containsPair(_peerId, ConstellationTrustBadge.contactOnly),
    );
    final badge = painter.trustByGraphId[_peerGraphId];
    expect(badge, isNotNull);
    expect(
      _style(badge!, painter.scheme, rtl: painter.rtl),
      _style(
        ConstellationTrustBadge.youTrust,
        painter.scheme,
        rtl: painter.rtl,
      ),
    );
  });

  for (final (scale, detail) in [
    (1.0, ConstellationDetailLevel.close),
    (_overviewScale, ConstellationDetailLevel.overview),
  ]) {
    testWidgets(
      'a direct contact loaded from the Field query paints outgoing trust at ${detail.name} zoom',
      (tester) async {
        final sent = <WireSent>[];
        await withRemoteWire(
          {'ConstellationFieldFetch': _contactOnlyResponse()},
          sent,
          (remote) async {
            final cubit = ConstellationStoreFixture(
              ConstellationRepository(remote),
              accountId: kRefEgo.id,
            ).createCubit(viewer: kRefEgo);
            await cubit.load();
            expect(sent.map((request) => request.operationName), [
              'ConstellationFieldFetch',
            ]);
            final field = cubit.state.field!;
            expect(field.directContactIds, contains(_peerId));
            expect(
              constellationTrustBadges(
                field: field,
                viewerId: kRefEgo.id,
              )[_peerId],
              ConstellationTrustBadge.contactOnly,
            );

            await pumpConstellationBody(
              tester,
              cubit,
              size: const Size(1200, 900),
              locale: const Locale('en'),
            );
            await _zoomTo(tester, cubit, scale);
            final painter = _rings(tester);
            expect(painter.frame.detail, detail);
            final node = find.byKey(TestIds.key(TestIds.graphNode(_peerId)));
            expect(node, findsOneWidget);
            expect(
              tester.getSemantics(node).label,
              allOf(
                contains('Ada'),
                contains(
                  lookupL10n(const Locale('en')).constellationTrustContactOnly,
                ),
              ),
            );
            final badge = painter.trustByGraphId[_peerGraphId]!;
            final circles = _circles(tester, find.byKey(_ringsKey));
            final body = painter.frame.bodies[_peerGraphId]!;
            final outgoingRim = constellationTrustRimOf(
              ConstellationTrustBadge.youTrust,
              body,
              painter.scheme,
            );
            if (detail == ConstellationDetailLevel.close) {
              final outgoing = _style(
                ConstellationTrustBadge.youTrust,
                painter.scheme,
                rtl: painter.rtl,
              );
              // Canvas paint stores color channels at float32 precision.
              final stroke = Paint()..color = outgoing.color;
              expect(
                (
                  style: _style(badge, painter.scheme, rtl: painter.rtl),
                  strokeColor: circles
                      .singleWhere(
                        (circle) => circle.style == PaintingStyle.stroke,
                      )
                      .color,
                ),
                (style: outgoing, strokeColor: stroke.color),
              );
            }
            expect(
              constellationTrustRimOf(badge, body, painter.scheme),
              allOf(isNotNull, equals(outgoingRim)),
              reason:
                  'The received badge resolves to a one-way rim for this node.',
            );
            if (detail == ConstellationDetailLevel.overview) {
              final stroke = Paint()..color = outgoingRim.color;
              expect(circles, [
                (
                  center: body.center,
                  radius: body.shortestSide / 2 - outgoingRim.width / 2,
                  color: stroke.color,
                  style: PaintingStyle.stroke,
                  strokeWidth: outgoingRim.width,
                ),
              ]);
            }
          },
        );
      },
    );

    for (final (pinState, description) in [
      ('blockedByMe', 'blocked'),
      ('accountDeleted', 'deleted account'),
      ('noAccess', 'unavailable'),
    ]) {
      testWidgets(
        'a pinned $description person shows only the state badge at ${detail.name} zoom',
        (tester) async {
          // The same pinned person paints trust at this zoom before any pin
          // state supersedes it.
          final control = await loadReferenceCubit(field: _field(pinned: true));
          addTearDown(control.close);
          await pumpConstellationBody(
            tester,
            control,
            size: const Size(1200, 900),
          );
          await _zoomTo(tester, control, scale);
          expect(
            _rings(tester).trustByGraphId,
            containsPair(_peerGraphId, ConstellationTrustBadge.youTrust),
          );
          expect(_circles(tester, find.byKey(_ringsKey)), isNotEmpty);
          await tester.pumpWidget(const SizedBox.shrink());

          final cubit = await loadReferenceCubit(
            field: _field(pinState: pinState),
          );
          addTearDown(cubit.close);
          await pumpConstellationBody(
            tester,
            cubit,
            size: const Size(1200, 900),
          );
          await _zoomTo(tester, cubit, scale);

          final painter = _rings(tester);
          expect(painter.frame.detail, detail);
          expect(
            constellationTrustBadges(
              field: cubit.state.field!,
              viewerId: kRefEgo.id,
            ),
            containsPair(_peerId, ConstellationTrustBadge.youTrust),
            reason:
                'The Field supplies the same trust badge alongside the pin state.',
          );
          final marker = find.byKey(
            ValueKey('constellation.pin_state.$pinState'),
          );
          expect(marker, findsOneWidget);
          final body = _globalRect(
            tester,
            find.byKey(_ringsKey),
            painter.frame.bodies[_peerGraphId]!,
          );
          final stateBadge = tester.getRect(marker);
          expect(stateBadge.center.dx, lessThan(body.center.dx));
          expect(stateBadge.center.dy, lessThan(body.center.dy));
          expect(
            _circles(tester, find.byKey(_ringsKey)),
            isEmpty,
            reason:
                'The pin state takes precedence over both the trust disc and the rim.',
          );
        },
      );
    }

    testWidgets(
      'attention dots stay at the end opposite Field badges at ${detail.name} zoom in LTR and RTL',
      (tester) async {
        final results = <TextDirection, Map<String, bool>>{};
        for (final direction in TextDirection.values) {
          final cubit = await loadReferenceCubit(
            field: _field(withRequest: true),
          );
          addTearDown(cubit.close);
          await pumpConstellationBody(
            tester,
            cubit,
            size: const Size(1200, 900),
            textDirection: direction,
            wrapBody: (body) => Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(highContrast: true),
                child: body,
              ),
            ),
          );
          await _zoomTo(tester, cubit, scale);
          final rings = _rings(tester);
          expect(rings.frame.detail, detail);
          final ringLayer = find.byKey(_ringsKey);
          final unreadLayer = find.byKey(_unreadKey);
          final unread =
              tester.widget<CustomPaint>(unreadLayer).painter!
                  as ConstellationFieldUnreadGlowPainter;
          expect(unread.highContrast, isTrue);
          expect(
            unread.glowSites.keys,
            unorderedEquals([_peerGraphId, _requestGraphId]),
          );
          final dots = _circles(tester, unreadLayer)
              .map((circle) => _circleBounds(tester, unreadLayer, circle))
              .toList();
          expect(dots, hasLength(2));
          final personBody = _globalRect(
            tester,
            ringLayer,
            rings.frame.bodies[_peerGraphId]!,
          );
          final requestBody = _globalRect(
            tester,
            ringLayer,
            rings.frame.bodies[_requestGraphId]!,
          );
          Rect dotFor(Rect body, Rect otherBody) => dots.singleWhere(
            (dot) =>
                (dot.center - body.center).distanceSquared <
                (dot.center - otherBody.center).distanceSquared,
          );
          final personDot = dotFor(personBody, requestBody);
          final requestDot = dotFor(requestBody, personBody);
          final status = tester.getRect(
            find.byKey(TestIds.key(TestIds.constellationRequestStatusMarker)),
          );
          final trustMarks = _circles(tester, ringLayer);
          final sign = direction == TextDirection.ltr ? 1 : -1;
          bool atEnd(Rect badge, Rect body) =>
              (badge.center.dx - body.center.dx) * sign > 0 &&
              badge.center.dy < body.center.dy;
          bool atStart(Rect badge, Rect body) =>
              (badge.center.dx - body.center.dx) * sign < 0 &&
              badge.center.dy < body.center.dy;

          // Request status uses the same slot at close and overview zoom.
          final checks = results[direction] = {
            'person dot at top end': atEnd(personDot, personBody),
            'Request dot at top end': atEnd(requestDot, requestBody),
            'Request status at top start': atStart(status, requestBody),
            'Request badges do not overlap': !status.overlaps(requestDot),
          };
          if (detail == ConstellationDetailLevel.close) {
            final disc = _circleBounds(
              tester,
              ringLayer,
              trustMarks.singleWhere(
                (mark) => mark.style == PaintingStyle.fill,
              ),
            );
            checks.addAll({
              'person trust disc at top start': atStart(disc, personBody),
              'person badges do not overlap': !disc.overlaps(personDot),
            });
          } else {
            // Overview replaces the corner disc with a full trust rim.
            final rim = trustMarks.single;
            expect(rim.style, PaintingStyle.stroke);
            expect(rim.strokeWidth, greaterThan(0));
            final halfStroke = rim.strokeWidth / 2;
            final outer = _globalRect(
              tester,
              ringLayer,
              Rect.fromCircle(
                center: rim.center,
                radius: rim.radius + halfStroke,
              ),
            );
            final inner = _globalRect(
              tester,
              ringLayer,
              Rect.fromCircle(
                center: rim.center,
                radius: rim.radius - halfStroke,
              ),
            );
            final startDiagonal = Offset(-sign * math.sqrt1_2, -math.sqrt1_2);
            final startStroke = Rect.fromPoints(
              inner.center + startDiagonal * (inner.width / 2),
              outer.center + startDiagonal * (outer.width / 2),
            );
            checks.addAll({
              'person trust rim follows the body edge':
                  (outer.center - personBody.center).distance < 0.01 &&
                  (outer.width - personBody.shortestSide).abs() < 0.01,
              'person trust rim crosses top start': atStart(
                startStroke,
                personBody,
              ),
              'top-start rim and dot rectangles do not overlap': !startStroke
                  .overlaps(personDot),
              'person dot clears the entire painted trust rim': _rimClearsRect(
                outer,
                inner,
                personDot,
              ),
            });
          }
          await tester.pumpWidget(const SizedBox.shrink());
        }
        final failures = [
          for (final direction in results.entries)
            for (final check in direction.value.entries)
              if (!check.value) '${direction.key.name}: ${check.key}',
        ];
        expect(failures, isEmpty);
      },
    );
  }

  for (final locale in [const Locale('en'), const Locale('ru')]) {
    testWidgets(
      'Field Text view explains an out-of-field direct contact in ${locale.languageCode}',
      (tester) async {
        await usePhoneSurface(tester);
        final cubit = await loadReferenceCubit(
          field: _contactOnlyField(),
        );
        addTearDown(cubit.close);
        cubit.setViewMode(ConstellationViewMode.text);
        await pumpConstellationBody(
          tester,
          cubit,
          size: kPhoneSurface,
          locale: locale,
          textScale: 1.3,
        );
        final row = find.byKey(const Key('constellation.text.person.ada'));
        expect(row, findsOneWidget);
        final note = find.descendant(
          of: row,
          matching: find.byKey(
            const Key('constellation.text.contact_only.ada'),
          ),
        );
        final noteText = find.descendant(of: note, matching: find.byType(Text));
        final text = tester.widget<Text>(noteText);
        expect(
          tester.renderObject<RenderParagraph>(noteText).didExceedMaxLines,
          isFalse,
        );
        expect(_visibilityIcons(row), findsNothing);
        expect(tester.takeException(), isNull);
        expect(
          text.data,
          allOf(
            _contactOnlyCopy(locale),
            isNot(contains('once you can see each other')),
          ),
        );
      },
    );

    testWidgets(
      'Field legend explains an out-of-field direct contact without an eye in ${locale.languageCode}',
      (tester) async {
        await usePhoneSurface(tester);
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            builder: (context, child) => MediaQuery.withClampedTextScaling(
              minScaleFactor: 1.3,
              maxScaleFactor: 1.3,
              child: child!,
            ),
            home: Scaffold(
              body: TenturaResponsiveScope(
                child: GraphLegendPanel(
                  mode: GraphLegendMode.constellation,
                  expanded: true,
                  onToggle: () {},
                ),
              ),
            ),
          ),
        );
        final row = find.byKey(
          const ValueKey('constellation.legend.trust.contactOnly'),
        );
        await tester.ensureVisible(row);
        await tester.pump();
        final label = tester
            .widget<Text>(find.descendant(of: row, matching: find.byType(Text)))
            .data;
        final swatch = find.descendant(
          of: row,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is CustomPaint &&
                widget.painter is ConstellationNodeRingPainter,
          ),
        );
        final paintedIcons = [
          for (final paint in tester.widgetList<CustomPaint>(swatch))
            if (paint.painter case final ConstellationNodeRingPainter painter)
              for (final badge in painter.trustByGraphId.values)
                _style(badge, painter.scheme, rtl: painter.rtl).icon,
        ];

        await tester.tap(row);
        await tester.pump(const Duration(milliseconds: 300));
        final hint = tester
            .widget<Text>(
              find.descendant(
                of: find.byType(Overlay),
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Text &&
                      widget.data ==
                          lookupL10n(locale).constellationTrustContactOnlyHint,
                ),
              ),
            )
            .data;
        expect(_visibilityIcons(row), findsNothing);
        expect(tester.takeException(), isNull);
        expect(
          {'label': label, 'hint': hint, 'swatch': paintedIcons},
          {
            'label': allOf(
              _contactOnlyCopy(locale),
              isNot('Contact without content'),
            ),
            'hint': allOf(
              _contactOnlyCopy(locale),
              isNot(
                contains(
                  "you don't see each other through the trust network yet",
                ),
              ),
            ),
            'swatch': isNot(contains(anyOf(_visibilityGlyphs))),
          },
        );
      },
    );
  }
}
