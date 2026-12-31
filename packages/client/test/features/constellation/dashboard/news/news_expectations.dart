import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news_row.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';

import '../../../../support/a11y_spoken.dart';
import '../../../../support/field_journey.dart';
import '../dashboard_fixture.dart';

const newsAuthorId = 'ann';
const newsPhotoId = 'photo-ann';
const unknownAuthorTitle = 'Bring seeds';

Map<String, dynamic> newsWire({required String viewerId}) {
  final response = dashboardWire(viewerId: viewerId, authorId: newsAuthorId);
  final field = response['constellationField'] as Map<String, dynamic>;
  final peers = field['peers'] as List<Map<String, dynamic>>;
  peers.single['image'] = {
    '__typename': 'v2_image',
    'id': newsPhotoId,
    'hash': '',
    'width': 100,
    'height': 100,
    'author_id': newsAuthorId,
    'created_at': '2026-09-01',
  };
  final requests = field['requests'] as List<Map<String, dynamic>>;
  field['requests'] = <Map<String, dynamic>>[
    ...requests,
    {
      ...requests.single,
      'id': 'req-without-peer',
      'authorId': 'missing-peer',
      'title': unknownAuthorTitle,
    },
  ];
  return response;
}

Finder inSurface(Finder surface, Finder matching) =>
    find.descendant(of: surface, matching: matching);

Finder eventRow(Finder news, String title) => find.ancestor(
  of: inSurface(news, find.textContaining(title, findRichText: true)),
  matching: find.byType(DashboardNewsRow),
);

void activateEventDismiss(WidgetTester tester, Finder row, String title) {
  final l10n = L10n.of(tester.element(row))!;
  final button = inSurface(
    row,
    find.bySemanticsLabel('${l10n.dashboardMarkRead}: $title'),
  );
  expect(button, findsOneWidget);
  final node = tester.getSemantics(button);
  expect(node, isSemantics(isButton: true, hasTapAction: true));
  node.owner!.performAction(node.id, SemanticsAction.tap);
}

void expectCompactEvents(
  WidgetTester tester,
  Finder news, {
  required bool russian,
}) {
  expect(inSurface(news, find.byType(DashboardNewsRow)), findsNWidgets(2));
  final titleEdges = <double>[];
  for (final title in ['Need tools', unknownAuthorTitle]) {
    final row = eventRow(news, title);
    expect(row, findsOneWidget);
    final avatar = inSurface(row, find.byType(TenturaAvatar));
    // Inspect painted paragraphs, regardless of whether the row author used
    // Text, Text.rich, or RichText. Inspect each render element only once.
    final paragraphs = find.byElementPredicate(
      (element) =>
          element is RenderObjectElement &&
          element.renderObject is RenderParagraph,
    );
    final chrome = {
      ...inSurface(avatar, paragraphs).evaluate(),
      ...inSurface(inSurface(row, find.byType(Icon)), paragraphs).evaluate(),
    };
    final requestText = inSurface(row, paragraphs)
        .evaluate()
        .where((element) => !chrome.contains(element))
        .map((element) => element.renderObject as RenderParagraph)
        .toList();
    expect(
      requestText.map(
        (paragraph) =>
            paragraph.text.toPlainText(includeSemanticsLabels: false),
      ),
      [title],
    );
    expect(avatar, findsOneWidget);
    expect(tester.getSize(avatar), const Size.square(32));
    final profile = tester.widget<TenturaAvatar>(avatar).profile;
    if (title == 'Need tools') {
      expect(profile.id, newsAuthorId);
      expect(profile.displayName, 'Ann');
      expect(profile.image?.id, newsPhotoId);
    } else {
      expect(profile.hasNoAvatar, isTrue);
      expect(
        inSurface(avatar, find.byType(ProfileAvatarInitials)),
        findsOneWidget,
      );
    }

    final paragraph = requestText.single;
    final titleLeft = paragraph.localToGlobal(Offset.zero).dx;
    titleEdges.add(titleLeft);
    expect(tester.getRect(avatar).right, lessThanOrEqualTo(titleLeft));
    expect(
      paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: 0, extentOffset: title.length),
          )
          .map((box) => box.top)
          .toSet(),
      hasLength(1),
      reason: 'Short titles fit on one line at normal text scale',
    );

    for (final decoration in [
      BeaconIdentityTile,
      TenturaAvatarBadge,
      TenturaUnreadDot,
      TenturaPresenceDot,
      ProfileAuthorStarBadge,
      Badge,
    ]) {
      expect(inSurface(row, find.byType(decoration)), findsNothing);
    }
    expect(
      tester
          .widgetList<Icon>(inSurface(row, find.byType(Icon)))
          .map((icon) => icon.icon),
      MediaQuery.sizeOf(tester.element(row)).width < 600
          ? isEmpty
          : [Icons.close],
    );
    expect(tester.getSize(row).height, greaterThanOrEqualTo(44));
    final close = inSurface(row, find.byType(TenturaDismissButton));
    expect(close, findsOneWidget);
    final closeSize = tester.getSize(close);
    expect(closeSize.width, greaterThanOrEqualTo(44));
    expect(closeSize.height, greaterThanOrEqualTo(44));

    final eventLabel = '${russian ? 'Новый запрос' : 'New request'} · $title';
    final markRead = russian
        ? 'Отметить прочитанным'
        : L10n.of(tester.element(close))!.dashboardMarkRead;
    final closeLabel = '$markRead: $title';
    final rowRect = tester.getRect(row).inflate(1);
    final controls = find.semantics
        .byPredicate((node) {
          if (node.isMergedIntoParent) return false;
          // The semantics root includes the device-pixel transform; the
          // widget bounds above are in logical test coordinates.
          final physical = semanticsRect(node);
          final dpr = tester.view.devicePixelRatio;
          final rect = Rect.fromPoints(
            physical.topLeft / dpr,
            physical.bottomRight / dpr,
          );
          return !rect.isEmpty &&
              rowRect.contains(rect.topLeft) &&
              rowRect.contains(rect.bottomRight) &&
              (spokenTextOf(node).isNotEmpty ||
                  node.getSemanticsData().hasAction(SemanticsAction.tap));
        })
        .evaluate()
        .toList();
    expect(
      controls.map(spokenTextOf),
      unorderedEquals([eventLabel, closeLabel]),
    );
    for (final control in controls) {
      expect(control, isSemantics(isButton: true, hasTapAction: true));
    }
  }
  expect(titleEdges.last, closeTo(titleEdges.first, 0.1));
  expect(tester.takeException(), isNull);
}
