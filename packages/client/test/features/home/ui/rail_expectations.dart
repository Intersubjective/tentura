import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/widget/account_nav_bar_avatar.dart';
import 'package:tentura/features/home/ui/widget/home_rail_account_footer.dart';
import 'package:tentura/features/home/ui/widget/home_rail_layout.dart';
import 'package:tentura/ui/l10n/l10n.dart';

final rail = find.byType(NavigationRail);
final railFab = inRail(find.byType(FloatingActionButton));
final railAccount = inRail(find.byType(HomeRailAccountFooter));
const regularWindow = Size(1024, 768);
const expandedWindow = Size(1440, 900);
const shortWindow = Size(667, 375);

Finder inRail(Finder finder) => find.descendant(of: rail, matching: finder);

// The separate account footer also says Profile when no name is loaded.
Finder railLabel(String label) => inRail(
  find.byElementPredicate(
    (e) =>
        e.widget is Text &&
        (e.widget as Text).data == label &&
        e.findAncestorWidgetOfExactType<HomeRailAccountFooter>() == null,
    description: 'rail destination $label',
  ),
);

void expectRailAvatar(WidgetTester tester, {required bool selected}) {
  final avatar = find.byElementPredicate(
    (e) =>
        e.widget is AccountNavBarAvatar &&
        e.findAncestorWidgetOfExactType<HomeRailAccountFooter>() == null,
  );
  expect(inRail(avatar), findsOneWidget);
  expect(tester.widget<AccountNavBarAvatar>(inRail(avatar)).selected, selected);
  final destination = find
      .ancestor(
        of: railLabel(L10n.of(tester.element(rail))!.profile),
        matching: find.bySubtype<InkResponse>(),
      )
      .first;
  expect(find.descendant(of: destination, matching: avatar), findsOneWidget);
}

Finder railCreate(String label) => inRail(find.bySemanticsLabel(label));

List<String> railLabels(L10n l10n) => [
  l10n.activityTabConversations,
  l10n.myWork,
  l10n.constellationNavLabel,
  l10n.inbox,
  l10n.profile,
];

void expectRailWidth(WidgetTester tester, {required bool extended}) {
  final width = extended ? 220.0 : 88.0;
  final widget = tester.widget<NavigationRail>(rail);
  expect((widget.extended, tester.getSize(rail).width), (extended, width));
  final l10n = L10n.of(tester.element(rail))!;
  for (final label in railLabels(l10n)) {
    final text = railLabel(label);
    expect(text, findsOneWidget);
    expect(tester.getSize(text).shortestSide, greaterThan(0), reason: label);
  }
}

void expectRailSelection(WidgetTester tester) {
  expectRailAvatar(tester, selected: false);
  final selected = inRail(find.byIcon(Icons.work));
  for (final icon in [
    Icons.work,
    Icons.forum_outlined,
    Icons.notifications_outlined,
    TenturaIcons.graph,
  ]) {
    expect(inRail(find.byIcon(icon)), findsOneWidget);
  }
  expect(inRail(find.byIcon(Icons.work_outline)), findsNothing);
  final scheme = Theme.of(tester.element(rail)).colorScheme;
  final selectedIcon = tester.widget<Icon>(selected);
  final iconColor =
      selectedIcon.color ?? IconTheme.of(tester.element(selected)).color;
  final iconAndIndicator = find.ancestor(
    of: selected,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Stack &&
          widget.children.any((child) => child is NavigationIndicator),
    ),
  );
  expect(iconAndIndicator, findsOneWidget);
  final indicator = find.descendant(
    of: iconAndIndicator,
    matching: find.byType(NavigationIndicator),
  );
  expect(indicator, findsOneWidget);
  expect(
    (
      tester.getSize(indicator),
      tester.widget<NavigationIndicator>(indicator).color,
      iconColor,
    ),
    (
      const Size(56, 32),
      scheme.secondaryContainer,
      scheme.onSecondaryContainer,
    ),
  );
}

void expectRailFab(WidgetTester tester) {
  expect(
    railFab,
    findsOneWidget,
    reason: 'New request FAB in the navigation rail',
  );
  final leading = tester.widget<NavigationRail>(rail).leading;
  expect(leading, isNotNull);
  expect(
    find.descendant(
      of: find.byWidget(leading!),
      matching: railFab,
      matchRoot: true,
    ),
    findsOneWidget,
  );
  final context = tester.element(railFab);
  final scheme = Theme.of(context).colorScheme;
  final l10n = L10n.of(context)!;
  final material = tester.widget<Material>(
    find.descendant(of: railFab, matching: find.byType(Material)).first,
  );
  final shape = material.shape;
  expect(shape, isA<RoundedRectangleBorder>());
  expect(
    (shape! as RoundedRectangleBorder).borderRadius.resolve(
      Directionality.of(context),
    ),
    BorderRadius.circular(16),
  );
  expect(
    (tester.getSize(railFab), material.color),
    (const Size.square(56), scheme.primaryContainer),
  );
  final icon = tester.widget<Icon>(
    find.descendant(of: railFab, matching: find.byType(Icon)).first,
  );
  final iconContext = tester.element(find.byWidget(icon));
  expect(
    icon.color ?? IconTheme.of(iconContext).color,
    scheme.onPrimaryContainer,
  );
  expect(railCreate(l10n.newBeacon), findsOneWidget);
}

void expectRailAndPaneFrame(WidgetTester tester) {
  final context = tester.element(rail);
  final railColor =
      tester.widget<NavigationRail>(rail).backgroundColor ??
      NavigationRailTheme.of(context).backgroundColor;
  final layout = tester.element(find.byType(HomeRailLayout));
  Color? frameColor;
  layout.visitAncestorElements((element) {
    final widget = element.widget;
    frameColor = switch (widget) {
      Material() => widget.color,
      ColoredBox() => widget.color,
      _ => null,
    };
    return frameColor == null;
  });
  expect(
    (railColor, frameColor),
    (context.tt.frame, context.tt.frame),
    reason: 'rail and the surface behind the desktop panes',
  );
}

Future<void> revealShortRailControls(WidgetTester tester) async {
  expect(
    tester.takeException(),
    isNull,
    reason: 'short rail must lay out without overflow',
  );
  final scrollable = inRail(find.byType(Scrollable));
  expect(
    scrollable,
    findsOneWidget,
    reason: 'rail contents must scroll in a short window',
  );
  final position = tester.state<ScrollableState>(scrollable).position;
  expect(position.maxScrollExtent, greaterThan(0));
  final l10n = L10n.of(tester.element(rail))!;
  final viewport = Offset.zero & shortWindow;
  for (final control in [
    railFab,
    for (final label in railLabels(l10n)) railLabel(label),
    railAccount,
  ]) {
    await tester.scrollUntilVisible(
      control,
      40,
      scrollable: scrollable,
      maxScrolls: 15,
    );
    await tester.pump();
    final rect = tester.getRect(control);
    expect(rect.width, greaterThan(0));
    expect(rect.height, greaterThan(0));
    expect(rect.top, greaterThanOrEqualTo(viewport.top));
    expect(rect.bottom, lessThanOrEqualTo(viewport.bottom));
    expect(control.hitTestable(), findsOneWidget);
  }
  expect(tester.takeException(), isNull);
}

// A circle enclosing the glyph, not a dot or a neighboring control.
Object? _circleAppearance(Widget widget) {
  return switch (widget) {
    DecoratedBox(:final decoration) => _circleDecoration(decoration),
    Ink(:final decoration) => _circleDecoration(decoration),
    Material(:final CircleBorder shape, :final color) => (
      shape,
      color,
    ),
    _ => null,
  };
}

Decoration? _circleDecoration(Decoration? value) => switch (value) {
  BoxDecoration(shape: BoxShape.circle) => value,
  ShapeDecoration(shape: CircleBorder()) => value,
  _ => null,
};

Finder circularGlyphDecoration(Finder glyph) => find.ancestor(
  of: glyph,
  matching: find.byWidgetPredicate((w) => _circleAppearance(w) != null),
);

void expectLabelInWindow(WidgetTester tester, Finder text, Size size) {
  expect(text, findsOneWidget);
  final rect = tester.getRect(text);
  expect(rect.shortestSide, greaterThan(0));
  expect(rect.left, greaterThanOrEqualTo(0));
  expect(rect.top, greaterThanOrEqualTo(0));
  expect(rect.right, lessThanOrEqualTo(size.width));
  expect(rect.bottom, lessThanOrEqualTo(size.height));
}

Object expectOnlyFieldRailDisk(WidgetTester tester) {
  final field = inRail(find.byIcon(TenturaIcons.graph));
  expect(field, findsOneWidget);
  final disk = circularGlyphDecoration(field);
  expect(disk, findsOneWidget);
  for (final icons in [
    [Icons.forum, Icons.forum_outlined],
    [Icons.work, Icons.work_outline],
    [Icons.notifications, Icons.notifications_outlined],
  ]) {
    final other = inRail(
      find.byWidgetPredicate((w) => w is Icon && icons.contains(w.icon)),
    );
    expect(other, findsOneWidget);
    expect(circularGlyphDecoration(other), findsNothing);
  }
  expect(tester.getRect(disk).contains(tester.getCenter(field)), isTrue);
  return _circleAppearance(tester.widget(disk))!;
}
