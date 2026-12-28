// The collapsed group of quiet forwards at the end of Activity, by what the
// viewer reads there.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/inbox/ui/widget/post_attention_row.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_card.dart';

import '../../support/quiet_forwards_client.dart';
import '../../support/quiet_forwards_contract.dart';
import 'activity_forward_removal_support.dart';

const quietReply = (
  id: 'Nreply',
  kind: 'roomActivityLowPriority',
  type: 'roomMessagePosted',
  text: 'Count me in',
);

ForwardedItem quietRequest(
  int number, {
  List<Forwarder> from = const [alexForwards],
  List<LiveEvent> events = const [],
}) => ForwardedItem(
  'Bquietreq${'$number'.padLeft(4, '0')}',
  'Quiet errand number $number.',
  isQuiet: true,
  preview: from,
  events: events,
);

ForwardedItem quietPost(
  int number, {
  List<Forwarder> from = const [alexForwards],
}) => ForwardedItem(
  'Bquietpst${'$number'.padLeft(4, '0')}',
  'Quiet lantern story $number.',
  isPost: true,
  isQuiet: true,
  preview: from,
);

ForwardedItem usualRequest() =>
    ForwardedItem('Busualreq0001', 'Fix the garden fence');

ForwardedItem usualPost() =>
    ForwardedItem('Busualpst0001', 'Concert in the old mill', isPost: true);

/// A quiet the viewer set by hand, which covers Requests and Posts.
Map<String, Object?> manualQuiet(Forwarder person) =>
    QuietPeer.quietRow(person.id, null, QuietWire.manual, null);

/// The group as it is on screen. Whatever stands below its header is in it:
/// it is the last thing in Activity.
class QuietGroup {
  QuietGroup(this.viewer);

  final Viewer viewer;

  WidgetTester get _tester => viewer.tester;

  static final _headerText = RegExp('^(Quiet|Тихо): ');

  Finder get header => find.textContaining(_headerText, findRichText: true);

  /// What the headers on screen say: one text, or none without a group.
  List<String> get headers => [
    for (final element in header.evaluate())
      (element.widget as RichText).text.toPlainText(),
  ];

  void expectHeader(String text, {String? reason}) =>
      expect(headers, [text], reason: reason);

  void expectNoGroup({String? reason}) =>
      expect(headers, isEmpty, reason: reason);

  double get _bottomOfHeader => _tester.getRect(header).bottom;

  /// The ordinary cards and rows on screen, from the top: the ids of their
  /// Requests and Posts.
  List<String> _shown(bool Function(Rect place) where) {
    final rows = [
      for (final element
          in find
              .byWidgetPredicate(
                (widget) =>
                    widget is RequestAttentionCard ||
                    widget is PostAttentionRow,
              )
              .evaluate())
        (
          id: switch (element.widget) {
            RequestAttentionCard(:final beacon) => beacon.id,
            PostAttentionRow(:final receipt) => '${receipt.beaconId}',
            _ => '',
          },
          place: _rectOf(element),
        ),
    ]..sort((a, b) => a.place.top.compareTo(b.place.top));
    return [
      for (final row in rows)
        if (where(row.place)) row.id,
    ];
  }

  static Rect _rectOf(Element element) {
    final box = element.renderObject! as RenderBox;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// The items of the group, in their order.
  List<String> get items => _shown((place) => place.top >= _bottomOfHeader);

  /// The items of the main stream above the group, or of the whole page when
  /// there is no group.
  List<String> get normalItems => header.evaluate().isEmpty
      ? _shown((_) => true)
      : _shown((place) => place.bottom <= _tester.getRect(header).top);

  /// Not built at all, not merely hidden.
  void expectNotBuilt(ForwardedItem item) => expect(
    find.textContaining(item.title, findRichText: true, skipOffstage: false),
    findsNothing,
    reason: item.title,
  );

  Future<void> toggle() => viewer.press(header);

  // --- «Show as usual» ---------------------------------------------------

  String get _showAsUsual => viewer.locale.languageCode == 'ru'
      ? 'Показывать как обычно'
      : 'Show as usual';

  Finder get controls => find.textContaining(_showAsUsual, findRichText: true);

  /// Whose control each one is, from the top: the person it stands next to.
  List<String> get controlOwners => [
    for (final control in controls.evaluate()) _ownerOf(control),
  ];

  Finder controlOf(Forwarder person) => find.byElementPredicate(
    (element) =>
        controls.evaluate().contains(element) &&
        _ownerOf(element) == person.name,
    description: '«$_showAsUsual» next to ${person.name}',
  );

  Set<String> get _people => {
    for (final item in viewer.server.items)
      for (final person in item.preview) person.name,
  };

  /// The nearest name inside the smallest part of the page that holds both
  /// the control and a name.
  String _ownerOf(Element control) {
    final middle = _rectOf(control).center.dy;
    String? owner;

    bool search(Element part) {
      final names = <({String name, double distance})>[];
      void visit(Element element) {
        if (element.widget case RichText(:final text)) {
          final words = text.toPlainText();
          if (!_headerText.hasMatch(words)) {
            for (final name in _people) {
              if (!words.contains(name)) continue;
              names.add((
                name: name,
                distance: (_rectOf(element).center.dy - middle).abs(),
              ));
            }
          }
        }
        element.visitChildren(visit);
      }

      visit(part);
      if (names.isEmpty) return false;
      names.sort((a, b) => a.distance.compareTo(b.distance));
      owner = names.first.name;
      return true;
    }

    if (!search(control)) {
      control.visitAncestorElements((ancestor) => !search(ancestor));
    }
    return owner ?? 'nobody';
  }
}

/// Runs [body] with Activity open and the group in it, if there is one.
void quietGroupTest(
  String description, {
  required List<ForwardedItem> Function() items,
  required Future<void> Function(Viewer viewer, QuietGroup group) body,
  Locale locale = const Locale('en'),
  Size size = tallPage,
  double textScale = 1,
  List<Map<String, Object?>> quiets = const [],
}) => forwardsTest(
  description,
  items: items,
  locale: locale,
  size: size,
  textScale: textScale,
  quiets: quiets,
  body: (viewer) => body(viewer, QuietGroup(viewer)),
);

/// Tall enough that every row of a short Activity is on screen.
const tallPage = Size(375, 3000);
