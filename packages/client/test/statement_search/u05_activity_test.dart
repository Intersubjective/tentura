// Statements in Activity: the card that asks the subject for a review, the
// card that brings the author a private response, and what each one opens.
//
// The whole app runs from its address to the server's answer and back to the
// screen; only the transport and the realtime source are faked. The server's
// receipts carry no name, wording, note or decision, exactly like the real
// ones, so whatever a card shows was read from the statement operations.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/app/router/root_router.dart' show RootRouter;
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/inbox/ui/widget/activity_stream_view.dart';
import 'package:tentura/features/inbox/ui/widget/tombstone_row.dart';

import '../support/a11y_spoken.dart';
import '../support/forward_outcome_wire.dart';
import '../support/keyboard_focus.dart';
import '../support/statement_app_harness.dart';
import '../support/statement_copy.dart';

const _en = Locale('en');
const _ru = Locale('ru');

const _activityPath = '/home/inbox';
const _refused = PeerRejection(1002);

const _words = 'Vera explains tax forms patiently.\nShe draws diagrams.';
const _freshWords = 'Vera explains every tax form.\nWith three diagrams.';
const _written = 'Alex restored our backups.\nTwice, at night.';
const _freshWritten = 'Alex restored all our backups.\nThree nights in a row.';
const _note = 'Please leave out the night work.\nThank you, though.';
const _freshNote = 'I would rather not mention nights.\nThe rest is fine.';

const _nina = Profile(id: 'Unina00000001', displayName: 'Nina Field');
const _ninasWords = 'Boris tunes pianos by ear.';
const _ninasNote = 'Happy to see this shared.';

/// Items that have nothing to do with statements, newest first. In time the
/// statement receipts come between the first and the second.
const _unrelated = [
  (title: 'Zinc roof repair', at: '2026-12-20T12:00:00.000Z'),
  (title: 'Copper gate hinges', at: '2026-12-20T10:00:00.000Z'),
  (title: 'Pine floor sanding', at: '2026-12-20T09:00:00.000Z'),
];
const _statementAt = '2026-12-20T11:00:00.000Z';
const _borisItem = (title: 'Birch fence', at: '2026-12-20T08:00:00.000Z');

final _close = RegExp(r'^Close$');
final _reportNote = RegExp(r'^Report note$');
final _whatYouWrote = RegExp(r'^What you wrote$');
final _decisionWords = RegExp('approv|declin', caseSensitive: false);

enum _Kind {
  review(
    presentationKey: 'statement_review_requested',
    eventType: 'statementReviewRequested',
    link: 'statementReview',
    detail: 'statementReviewDetail',
    argument: 'revisionId',
    labelPattern: r'^About you · Review requested$',
    actionPattern: r'^Review$',
  ),
  response(
    presentationKey: 'statement_response',
    eventType: 'statementResponse',
    link: 'statementResponse',
    detail: 'statementResponseDetail',
    argument: 'responseId',
    labelPattern: 'Responded to your statement',
    actionPattern: r'^Read note$',
  );

  const _Kind({
    required this.presentationKey,
    required this.eventType,
    required this.link,
    required this.detail,
    required this.argument,
    required this.labelPattern,
    required this.actionPattern,
  });

  final String presentationKey;
  final String eventType;

  /// The query parameter of the server's notification links.
  final String link;
  final String detail;
  final String argument;
  final String labelPattern;
  final String actionPattern;

  RegExp get label => RegExp(labelPattern);
  RegExp get action => RegExp(actionPattern);

  String address(String id) => '$_activityPath?$link=$id';
}

/// A review waiting for its subject, or a response waiting for its author.
class _Item {
  _Item(
    this.kind,
    this.id, {
    required this.person,
    required this.text,
    this.owner = accountA,
    this.note = '',
    this.decision = 'declined',
  });

  final _Kind kind;
  final String id;

  /// Whose Activity it is in.
  final Profile owner;

  /// The author of the reviewed words, or the subject who responded.
  Profile person;
  String text;
  String note;
  String decision;

  /// Whether the server lets the owner see it.
  bool visible = true;

  /// Whether the owner's feed lists it, if not as [visible] says.
  bool? listed;

  String get revisionId => 'R-$id';

  List<String> get secrets => [
    person.displayName,
    ...text.split('\n'),
    if (kind == _Kind.response) ...note.split('\n'),
  ];
}

_Item _review() => _Item(_Kind.review, 'a', person: maria, text: _words);

_Item _response({String decision = 'declined'}) => _Item(
  _Kind.response,
  'a',
  person: alex,
  text: _written,
  note: _note,
  decision: decision,
);

_Item _itemOf(_Kind kind) => switch (kind) {
  _Kind.review => _review(),
  _Kind.response => _response(),
};

/// The server's Activity and statement operations for both accounts.
class _Server {
  _Server(this._app) {
    _app.peer
      ..people[_nina.id] = _nina
      ..surroundings.addAll({
        'attentionFeed': _feed,
        'attentionSurfaceSummary': _summary,
        'attentionMarkSeen': 1,
        'attentionMarkSeenForBeacon': 1,
        'attentionMarkUnseen': 1,
        'activityOffers': {
          '__typename': 'v2_ActivityOfferPage',
          'totalCount': 0,
          'nextCursor': null,
          'items': const <Object?>[],
        },
      })
      ..answers.addAll({
        'statementReviewList': (call) => [
          for (final item in _visible(call.account, _Kind.review))
            _reviewWire(item),
          // The server lists decided reviews, too.
          for (final item in approved)
            if (item.owner.id == call.account)
              _reviewWire(item, decision: 'approved'),
        ],
        'statementReviewDetail': (call) async =>
            _reviewWire(await _read(call, _Kind.review)),
        'statementOwnList': (call) => [
          for (final item in _visible(call.account, _Kind.response))
            ownRow(item.id, subject: item.person, text: item.text),
        ],
        'statementResponseDetail': (call) async {
          final item = await _read(call, _Kind.response);
          return {
            '__typename': 'v2_StatementResponse',
            'revisionId': item.revisionId,
            'subjectId': item.person.id,
            'text': item.text,
            'decision': item.decision,
            'note': item.note,
          };
        },
      })
      ..intercept = (request) {
        if (request.url.path.endsWith('/graphql') && request.body.isNotEmpty) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if ('${body['query']}'.startsWith('mutation')) {
            mutations.add('${body['operationName']}');
          }
        }
        return null;
      };
  }

  final StatementApp _app;
  final items = <_Item>[];
  final approved = <_Item>[];
  List<({String title, String at})> unrelated = _unrelated;

  /// Every mutation the client sent, by operation name.
  final mutations = <String>[];

  /// Holds back the answers to detail reads, once set.
  Completer<void>? gate;

  Iterable<_Item> _visible(String account, _Kind kind) => items.where(
    (item) => item.visible && item.owner.id == account && item.kind == kind,
  );

  /// Unknown, hidden and somebody else's are all refused alike.
  Future<_Item> _read(StatementCall call, _Kind kind) async {
    final found = _visible(
      call.account,
      kind,
    ).where((item) => item.revisionId == call.args[kind.argument]).firstOrNull;
    await gate?.future;
    return found ?? (throw _refused);
  }

  static Map<String, Object?> _reviewWire(_Item item, {String? decision}) =>
      reviewRow(
        item.id,
        author: item.person,
        subject: item.owner,
        text: item.text,
        decision: decision,
      );

  List<_Item> _shown(String account) => [
    for (final item in items)
      if (item.owner.id == account && (item.listed ?? item.visible)) item,
  ];

  Object _feed(String account) {
    final rows = [
      for (final other
          in account == accountA.id ? unrelated : const [_borisItem])
        attentionStreamRowWire(
          id: 'N-${other.title}',
          itemKind: 'receipt',
          beaconId: 'B${other.title.hashCode}',
          title: other.title,
          createdAt: other.at,
          seenAt: other.at,
        ),
      for (final item in _shown(account)) _receipt(item),
    ]..sort((a, b) => '${b['createdAt']}'.compareTo('${a['createdAt']}'));
    return {
      '__typename': 'v2_AttentionFeed',
      'summary': {
        '__typename': 'v2_AttentionSummary',
        'unreadTotal': _shown(account).length,
        'needsYouTotal': 0,
      },
      'page': {
        '__typename': 'v2_AttentionPage',
        'nextCursor': null,
        'items': rows,
      },
    };
  }

  Object _summary(String account) => {
    '__typename': 'v2_AttentionSurfaceSummary',
    'unreadTotal': _shown(account).length,
    'needsYouTotal': 0,
    'myDeskDot': false,
    'myDeskCount': 0,
    'forYouDot': _shown(account).isNotEmpty,
    'forYouSweepEligible': true,
    'forYouReceiptSweepEligible': true,
  };

  /// The very receipt the server's Activity dispatch writes.
  static Map<String, Object?> _receipt(_Item item) => {
    ...attentionStreamRowWire(
      id: 'N-${item.kind.name}-${item.id}',
      itemKind: 'receipt',
      beaconId: '',
      kind: 'reviewReady',
      title: item.kind == _Kind.review ? 'Ready for review' : 'New response',
      createdAt: _statementAt,
      presentationPayloadJson: jsonEncode({'eventType': item.kind.eventType}),
    ),
    'body': item.kind == _Kind.review
        ? 'Something in Activity is waiting for your review'
        : 'There is a private message for you in Activity',
    'actionUrl': '/#${item.kind.address(item.revisionId)}',
    'sourceEventKey': '${item.kind.eventType}:${item.revisionId}',
    'destinationKind': 'safeTerminal',
    'targetEntityId': item.revisionId,
    'presentationKey': item.kind.presentationKey,
    for (final field in [
      'beaconId',
      'beaconTitle',
      'beaconAuthorId',
      'beaconAuthorName',
      'allowsForward',
    ])
      field: null,
  };
}

/// One person reading Activity.
class _Reader {
  _Reader(this.tester, this.app, {this.locale = _en}) : server = _Server(app);

  final WidgetTester tester;
  final StatementApp app;
  final Locale locale;
  final _Server server;

  Future<void> open([String path = _activityPath]) =>
      app.openAt(path, locale: locale);

  /// Opens Activity with [item] on it.
  Future<void> openWith(_Item item) async {
    server.items.add(item);
    await open();
    expectCards(item.kind, 1);
  }

  /// The server's own hint: it names the account and nothing else.
  Future<void> invalidate() async {
    app.realtime.emitChange(
      RealtimeEntityChange(
        kind: RealtimeEntityKind.notification,
        aggregateId: accountA.id,
        operation: RealtimeOperation.update,
        source: RealtimeChangeSource.serverInvalidation,
      ),
    );
    await app.settle(rounds: 20);
  }

  Future<void> resume() async {
    app.realtime.emitCatchUp(
      accountId: accountA.id,
      reason: RealtimeCatchUpReason.appResumed,
    );
    await app.settle(rounds: 20);
  }

  /// Text that reads as the catalog's message for [english].
  Finder label(RegExp english) => find.descendant(
    of: find.byType(MaterialApp),
    matching: _RichOnly(findMessage(english, locale)),
  );

  /// The same, where a finger reaches it.
  Finder reachable(RegExp english) => label(english).hitTestable();

  Finder words(String text) => findWords(text).hitTestable();

  void expectCards(_Kind kind, int count) {
    expect(label(kind.label), findsNWidgets(count), reason: 'Cards: $kind');
    expect(label(kind.action), findsNWidgets(count), reason: 'Actions: $kind');
  }

  Future<void> press(Finder target) async {
    expect(target, findsOneWidget);
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await app.settle();
  }

  int reads(_Kind kind) => app.peer.callsTo(kind.detail).length;

  /// Opens the only card of [item] and waits for what it shows.
  Future<void> openItem(_Item item) async {
    await press(label(item.kind.action));
    await expectOpen(item);
  }

  Future<void> expectOpen(_Item item) async {
    await app.until(
      'the ${item.kind.name} is open',
      () => words(item.text).evaluate().isNotEmpty && !activityInReach,
    );
    expect(words(item.text), findsOneWidget);
    expect(words(item.person.displayName), findsWidgets);
    if (item.kind == _Kind.response) {
      expect(words(item.note), findsOneWidget);
      expect(reachable(_whatYouWrote), findsOneWidget);
    }
  }

  /// Closes what [openItem] opened, the way a person does: a review by Back,
  /// a response by its Close.
  Future<void> closeItem(_Item item) => switch (item.kind) {
    _Kind.review => app.goBack(),
    _Kind.response => press(reachable(_close)),
  };

  bool get activityInReach => server.unrelated.every(
    (other) => find.text(other.title).hitTestable().evaluate().isNotEmpty,
  );

  /// Activity is what the person sees and can use.
  void expectActivity() {
    expect(app.address, _activityPath);
    expect(heading, findsOneWidget);
    for (final other in server.unrelated) {
      expect(find.text(other.title).hitTestable(), findsOneWidget);
    }
    for (final only in [_reportNote, _whatYouWrote]) {
      expect(label(only), findsNothing);
    }
  }

  /// The title on the page itself, not that of the tab.
  Finder get heading => find.descendant(
    of: find.byType(CustomScrollView),
    matching: _RichOnly(findMessage(RegExp(r'^Activity$'), locale)),
  );

  Finder get dot => find.bySemanticsIdentifier('activity-surface-unread-dot');

  /// The unrelated titles as they stand on the page, from the top.
  List<String> get order => ([
    for (final other in server.unrelated)
      if (find.text(other.title).evaluate().isNotEmpty) other.title,
  ]..sort((a, b) => _y(a).compareTo(_y(b))));

  double _y(String title) => tester.getCenter(find.text(title)).dy;

  /// All that the page's counts add up to.
  int get counted {
    final counts = [
      for (final text in textsOnScreen(tester))
        if (RegExp(r'^\d+ (updates?|for you)\b').hasMatch(text))
          for (final number in RegExp(r'\d+').allMatches(text))
            int.parse(number[0]!),
    ];
    return counts.fold(0, (sum, count) => sum + count);
  }

  /// In the widget tree, also where it is not drawn, and in the semantics.
  List<String> get everything => [
    for (final widget in tester.widgetList(
      find.byWidgetPredicate((_) => true, skipOffstage: false),
    ))
      ...switch (widget) {
        RichText(:final text) => [text.toPlainText()],
        EditableText(:final controller) => [controller.text],
        Tooltip(:final message?) => [message],
        Semantics(:final properties) => [
          ?properties.label,
          ?properties.value,
          ?properties.hint,
          ?properties.tooltip,
        ],
        _ => const <String>[],
      },
    ...spokenNodes(),
  ];

  void expectNowhere(Iterable<String> texts) {
    final all = everything.join('\n');
    for (final text in texts) {
      expect(all, isNot(contains(text)));
    }
  }

  Future<void> openTab(String name) => press(
    find.descendant(
      of: find.byType(HomeBottomNavigationBar),
      matching: find.text(name),
    ),
  );

  /// Neither the page nor anything that navigation restores knows [texts].
  Future<void> expectForgotten(Iterable<String> texts) async {
    expectNowhere(texts);
    await openTab('Requests');
    expect(app.address, isNot(_activityPath));
    expectNowhere(texts);
    await openTab('Activity');
    expectActivity();
    expectNowhere(texts);
    await app.goBack();
    expectNowhere(texts);
    await openTab('Activity');
    expectActivity();
    expectNowhere(texts);
  }

  /// The one message saying that something cannot be shown.
  Future<String> unavailableMessage() async {
    final message = RegExp(
      "available|(couldn|can)['’]t (show|open)",
      caseSensitive: false,
    );
    List<String> shown() =>
        textsOnScreen(tester).where(message.hasMatch).toList();
    await app.until('a message is shown', () => shown().isNotEmpty);
    expect(shown(), hasLength(1));
    // Word for word in the catalog, so nothing was filled in.
    expect(_catalog(_en).values, contains(shown().single));
    return shown().single;
  }

  /// Until a passing message, like a snack bar, is gone.
  Future<void> letMessagesPass() => app.settle(rounds: 120);

  Future<void> focusAndEnter(Finder action) async {
    focus(action);
    await tester.pump();
    expect(labelHasPrimaryFocus(action), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
  }

  void focus(Finder action) {
    expect(action, findsOneWidget);
    Focus.of(tester.element(action)).requestFocus();
  }

  /// The title of the first item below [action], or null.
  String? itemAfter(Finder action) {
    final y = tester.getCenter(action).dy;
    return order.where((title) => _y(title) > y).firstOrNull;
  }

  /// The focus is on the item [title], on any of its controls, or on the
  /// heading of the page when [title] is null, and on nothing wider.
  void expectFocusOn(String? title) {
    final node = FocusManager.instance.primaryFocus;
    expect(node, isNotNull);
    expect(node, isNot(isA<FocusScopeNode>()), reason: 'The focus was lost');
    final focused = node!.rect;
    bool isLevelWith(Finder target) {
      final rect = tester.getRect(target);
      return rect.top < focused.bottom && focused.top < rect.bottom;
    }

    expect(
      [
        if (isLevelWith(heading)) null,
        for (final item in order)
          if (isLevelWith(find.text(item))) item,
      ],
      [title],
      reason: 'The focus is at $focused',
    );
  }
}

/// Only the text itself, not an icon button whose tooltip reads the same.
class _RichOnly extends ChainedFinder {
  _RichOnly(super.parent);

  @override
  String get description => parent.describeMatch(Plurality.many);

  @override
  Iterable<Element> filter(Iterable<Element> parentCandidates) =>
      parentCandidates.where((element) => element.widget is RichText);
}

Map<String, String> _catalog(Locale locale) => {
  for (final MapEntry(:key, :value)
      in (jsonDecode(
                File(
                  'l10n/app_${locale.languageCode}.arb',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>)
          .entries)
    if (!key.startsWith('@') && value is String) key: value,
};

/// Declares a test of Activity, with a screen reader on.
void _activityTest(
  String description,
  Future<void> Function(WidgetTester tester, _Reader reader) body, {
  Locale locale = _en,
}) => statementTest(description, (tester, app) async {
  final semantics = tester.ensureSemantics();
  try {
    await body(tester, _Reader(tester, app, locale: locale));
  } finally {
    semantics.dispose();
  }
});

void main() {
  group('A request to review a statement', () {
    _activityTest(
      'is one card with the author, their words and a way to review them',
      (tester, reader) async {
        reader.server.approved.add(
          _Item(
            _Kind.review,
            'old',
            person: alex,
            text: 'Vera lent me a ladder.',
          ),
        );
        await reader.openWith(_review());

        expect(findWords(maria.displayName), findsOneWidget);
        expect(findWords('Wrote about you'), findsOneWidget);
        expect(findWords(_words), findsOneWidget);
        // A review that was decided long ago asks for nothing.
        reader
          ..expectNowhere(['Vera lent me a ladder.', alex.displayName])
          ..expectActivity();
      },
    );

    _activityTest(
      'keeps its own author and words next to another one',
      (tester, reader) async {
        const others = 'Vera found the missing keys.';
        reader.server.items.addAll([
          _review(),
          _Item(_Kind.review, 'c', person: alex, text: others),
        ]);
        await reader.open();

        reader.expectCards(_Kind.review, 2);
        double y(Finder finder) => tester.getCenter(finder).dy;
        final actions = reader.label(_Kind.review.action);
        final tops = [y(actions.at(0)), y(actions.at(1))]..sort();
        final cards = [
          for (final (author, text) in [
            (maria.displayName, _words),
            (alex.displayName, others),
          ])
            (y(findWords(author)), y(findWords(text))),
        ]..sort((a, b) => a.$2.compareTo(b.$2));
        // Name and words of one card stand together, before the next card.
        expect(cards[0].$1, lessThan(tops[0]));
        expect(cards[0].$2, lessThan(tops[0]));
        expect(cards[1].$1, inExclusiveRange(tops[0], tops[1]));
        expect(cards[1].$2, inExclusiveRange(tops[0], tops[1]));
      },
    );

    _activityTest(
      'opens the wording of that moment to read, with nothing to decide',
      (tester, reader) async {
        final item = _review();
        await reader.openWith(item);
        expect(findWords(_words), findsOneWidget);
        final before = reader.reads(_Kind.review);

        item.text = _freshWords;
        await reader.openItem(item);
        final reads = reader.app.peer
            .callsTo('statementReviewDetail')
            .skip(before)
            .toList();
        expect(reads, hasLength(1));
        expect(reads.single.args, {'revisionId': 'R-a'});
        expect(
          textsOnScreen(
            tester,
          ).where(RegExp('^(approve|decline)', caseSensitive: false).hasMatch),
          isEmpty,
        );
        expect(find.byType(EditableText).hitTestable(), findsNothing);

        await reader.closeItem(item);
        reader.expectActivity();
        expect(reader.app.peer.callsTo('statementDecide'), isEmpty);
      },
    );
  });

  group('A response to a statement', () {
    for (final decision in ['approved', 'declined']) {
      _activityTest(
        'that $decision is one card that names the subject and gives neither '
        'the note nor the decision away',
        (tester, reader) async {
          await reader.openWith(_response(decision: decision));
          // The badge is read out as well.
          await reader.invalidate();

          expect(reader.dot, findsOneWidget);
          expect(findWords(alex.displayName), findsOneWidget);
          reader
            ..expectCards(_Kind.response, 1)
            ..expectNowhere(_note.split('\n'));
          expect(reader.everything.where(_decisionWords.hasMatch), isEmpty);
        },
      );

      _activityTest(
        'that $decision opens with the note and wording of that moment, and '
        'closing it sends nothing',
        (tester, reader) async {
          final item = _response(decision: decision);
          await reader.openWith(item);
          final before = reader.reads(_Kind.response);
          item
            ..text = _freshWritten
            ..note = _freshNote;
          await reader.openItem(item);

          final reads = reader.app.peer
              .callsTo('statementResponseDetail')
              .skip(before);
          expect(reads, isNotEmpty, reason: 'Read again when opened');
          expect({for (final call in reads) call.args['responseId']}, {'R-a'});
          expect(
            find
                .textContaining(
                  RegExp(r"^Alex Stone['’]s response$"),
                  findRichText: true,
                )
                .hitTestable(),
            findsOneWidget,
          );
          final (shown, other) = decision == 'approved'
              ? ('Approved', 'Declined')
              : ('Declined', 'Approved');
          expect(
            reader.words('$shown · Only you received this note'),
            findsOneWidget,
          );
          expect(findWords(other), findsNothing);
          expect(reader.reachable(_reportNote), findsOneWidget);
          expect(reader.reachable(_close), findsOneWidget);

          reader.server.mutations.clear();
          await reader.press(reader.reachable(_close));
          reader.expectActivity();
          expect(reader.server.mutations, isEmpty);
        },
      );
    }
  });

  group('Reporting a note', () {
    List<Object?> reported(_Reader reader) => [
      for (final call in reader.app.peer.callsTo('statementResponseReport'))
        call.args,
    ];

    /// What [act] puts on the screen, all of it from the catalog.
    Future<List<String>> read(
      WidgetTester tester,
      Future<void> Function() act,
    ) async {
      final before = textsOnScreen(tester);
      await act();
      final added = textsBeyond(textsOnScreen(tester), before);
      for (final text in added) {
        expect(StatementCopy(_en).knows(text), isTrue, reason: text);
      }
      return added;
    }

    Future<void> tapTwice(WidgetTester tester, _Reader reader) async {
      final action = reader.reachable(_reportNote);
      expect(action, findsOneWidget);
      final at = tester.getCenter(action);
      await tester.tapAt(at);
      await tester.tapAt(at);
      await reader.app.settle();
    }

    _activityTest(
      'twice in quick succession sends one report and confirms it',
      (tester, reader) async {
        final item = _response();
        await reader.openWith(item);
        await reader.openItem(item);

        final shown = await read(tester, () => tapTwice(tester, reader));
        expect(reported(reader), [
          {'revisionId': 'R-a'},
        ]);
        expect(shown, isNotEmpty, reason: 'The report is confirmed');
      },
    );

    _activityTest(
      'again right after the first was answered sends nothing more',
      (tester, reader) async {
        final item = _response();
        await reader.openWith(item);
        await reader.openItem(item);

        final action = reader.reachable(_reportNote);
        await tester.tap(action);
        await reader.app.settle(rounds: 2);
        expect(reported(reader), hasLength(1));
        // It may be gone or disabled by now.
        if (action.evaluate().isNotEmpty) await tester.tap(action);
        await reader.app.settle();
        expect(reported(reader), hasLength(1));
      },
    );

    _activityTest(
      'that fails says so, keeps the note, and is sent again only on request',
      (tester, reader) async {
        final item = _response();
        await reader.openWith(item);
        await reader.openItem(item);
        reader.app.peer.answers['statementResponseReport'] = connectionLost;

        final failure = await read(tester, () => tapTwice(tester, reader));
        expect(failure, isNotEmpty, reason: 'The failure is explained');
        await reader.letMessagesPass();
        expect(reader.words(_note), findsOneWidget);
        expect(reported(reader), hasLength(1), reason: 'No retry by itself');

        reader.app.peer.answers.remove('statementResponseReport');
        final confirmation = await read(
          tester,
          () => reader.press(reader.reachable(_reportNote)),
        );
        expect(reported(reader), [
          {'revisionId': 'R-a'},
          {'revisionId': 'R-a'},
        ]);
        expect(confirmation, isNotEmpty);
        expect(confirmation, isNot(failure));
      },
    );
  });

  for (final kind in _Kind.values) {
    group('With a ${kind.name}', () {
      _activityTest(
        'the card, the counts and the dot follow it from hidden to visible to '
        'hidden, and nothing else moves',
        (tester, reader) async {
          final item = _itemOf(kind)..visible = false;
          reader.server.items.add(item);
          await reader.open();
          await reader.invalidate();
          final titles = [for (final other in _unrelated) other.title];
          final counted = reader.counted;

          void expectHidden() {
            reader
              ..expectCards(kind, 0)
              ..expectNowhere(item.secrets)
              ..expectActivity();
            expect(reader.dot, findsNothing);
            expect(reader.order, titles);
            expect(reader.counted, counted);
          }

          expect(counted, _unrelated.length);
          expectHidden();

          item.visible = true;
          await reader.invalidate();
          reader
            ..expectCards(kind, 1)
            ..expectActivity();
          expect(findWords(item.person.displayName), findsOneWidget);
          expect(reader.dot, findsOneWidget);
          expect(reader.order, titles);
          // A section without a count is fine, a wrong count is not.
          expect(reader.counted - counted, isIn([0, 1]));

          item.visible = false;
          await reader.invalidate();
          expectHidden();
        },
      );

      _activityTest(
        'a receipt whose content the server refuses is neither shown nor '
        'counted',
        (tester, reader) async {
          final item = _itemOf(kind)
            ..visible = false
            ..listed = false;
          reader.server.items.add(item);
          await reader.open();
          final without = textsOnScreen(tester);
          final counted = reader.counted;
          expect(counted, _unrelated.length);

          // Access ended between the two reads.
          item.listed = true;
          await reader.invalidate();
          expect(textsBeyond(textsOnScreen(tester), without), isEmpty);
          expect(reader.counted, counted);
          reader
            ..expectActivity()
            ..expectNowhere(item.secrets);
        },
      );

      _activityTest(
        'a person whose name cannot be read is called Someone',
        (tester, reader) async {
          final item = _itemOf(kind);
          reader.app.peer.people.remove(item.person.id);
          await reader.openWith(item);

          expect(findWords('Someone'), findsOneWidget);
          reader.expectNowhere([item.person.displayName, item.person.id]);
        },
      );

      for (final (trigger, refresh)
          in <(String, Future<void> Function(_Reader))>[
            ('a realtime invalidation', (reader) => reader.invalidate()),
            ('the app resuming', (reader) => reader.resume()),
          ]) {
        _activityTest(
          'losing access closes the open one after $trigger and leaves no '
          'trace behind',
          (tester, reader) async {
            final item = _itemOf(kind)..visible = false;
            reader.server.items.add(item);
            await reader.open();
            final without = textsOnScreen(tester);
            item.visible = true;
            await reader.invalidate();
            await reader.openItem(item);

            item.visible = false;
            await refresh(reader);
            reader
              ..expectActivity()
              ..expectCards(kind, 0);
            expect(find.byType(TombstoneRow), findsNothing);
            for (final text in textsBeyond(textsOnScreen(tester), without)) {
              expect(
                _catalog(_en).values,
                contains(text),
                reason: 'Only a general message may remain',
              );
            }
            await reader.expectForgotten(item.secrets);
          },
        );
      }

      _activityTest(
        'one opened by a link stays open while the server still allows it, '
        'also without a card',
        (tester, reader) async {
          // Its card may have been dismissed, or be on a later page.
          final item = _itemOf(kind)..listed = false;
          reader.server.items.add(item);
          await reader.open(kind.address('R-a'));
          await reader.expectOpen(item);

          await reader.invalidate();
          await reader.resume();
          await reader.expectOpen(item);

          item.visible = false;
          await reader.invalidate();
          reader
            ..expectActivity()
            ..expectNowhere(item.secrets);
        },
      );

      for (final (moment, follow)
          in <(String, Future<void> Function(_Reader, String))>[
            ('when the app starts', (reader, link) => reader.open(link)),
            (
              'while Settings are open',
              (reader, link) async {
                await reader.open('/settings');
                await reader.app.followLink(link);
              },
            ),
            (
              'while Activity is open, and again after closing it',
              (reader, link) async {
                await reader.open();
                await reader.app.followLink(link);
                await reader.expectOpen(reader.server.items.single);
                await reader.closeItem(reader.server.items.single);
                reader.expectActivity();
                await reader.app.followLink(link);
              },
            ),
          ]) {
        _activityTest('its link opens it over Activity $moment', (
          tester,
          reader,
        ) async {
          final item = _itemOf(kind);
          reader.server.items.add(item);
          await follow(reader, kind.address('R-a'));
          await reader.expectOpen(item);
          expect(reader.app.peer.callsTo(kind.detail).last.args, {
            kind.argument: 'R-a',
          });

          await reader.closeItem(item);
          reader.expectActivity();
          // The address must not bring it back.
          await reader.invalidate();
          reader.expectActivity();
        });
      }

      for (final start in [_activityPath, '/settings']) {
        _activityTest(
          'a tapped notification opens it over Activity from $start',
          (
            tester,
            reader,
          ) async {
            final item = _itemOf(kind);
            reader.server.items.add(item);
            await reader.open(start);
            unawaited(
              GetIt.I<RootRouter>().openFromNotificationLink(
                'https://tentura.example/#${kind.address('R-a')}',
              ),
            );
            await reader.app.settle();
            await reader.expectOpen(item);

            await reader.closeItem(item);
            reader.expectActivity();
            expect(
              find.byType(ActivityStreamView, skipOffstage: false),
              findsOneWidget,
              reason: 'No second Activity behind it',
            );
          },
        );
      }

      _activityTest(
        'a lost connection while access is checked again leaves it open',
        (tester, reader) async {
          final item = _itemOf(kind);
          await reader.openWith(item);
          await reader.openItem(item);
          reader.app.peer.answers[kind.detail] = connectionLost;
          await reader.invalidate();
          await reader.expectOpen(item);
        },
      );

      /// What the server refuses, with nothing to tell one from another.
      void addRefused(_Reader reader) => reader.server.items.addAll([
        _itemOf(kind)..visible = false,
        _Item(
          kind,
          'foreign',
          owner: accountB,
          person: _nina,
          text: _ninasWords,
          note: _ninasNote,
        ),
      ]);
      const ids = ['R-unknown', 'R-a', 'R-foreign'];

      void expectPrivate(_Reader reader) {
        reader
          ..expectActivity()
          ..expectNowhere([
            for (final item in reader.server.items) ...item.secrets,
          ]);
        expect(reader.everything.where(_decisionWords.hasMatch), isEmpty);
      }

      for (final (what, id) in [
        ('an unknown', ids[0]),
        ('a hidden', ids[1]),
        ('another account’s', ids[2]),
      ]) {
        _activityTest(
          'a link to $what one leaves Activity usable, with the same message '
          'as any other refusal',
          (tester, reader) async {
            addRefused(reader);
            await reader.open(kind.address(id));
            final message = await reader.unavailableMessage();
            expectPrivate(reader);

            for (final other in ids) {
              await reader.letMessagesPass();
              await reader.app.followLink(kind.address(other));
              expect(await reader.unavailableMessage(), message);
              expectPrivate(reader);
            }
            expect(
              {
                for (final call in reader.app.peer.callsTo(kind.detail))
                  call.args[kind.argument],
              },
              ids.toSet(),
              reason: 'The server was asked about each',
            );
          },
        );
      }

      _activityTest(
        'a card the server refuses to open gives the message of a refused link',
        (tester, reader) async {
          final item = _itemOf(kind);
          await reader.openWith(item);
          item.visible = false;
          await reader.press(reader.label(kind.action));
          final message = await reader.unavailableMessage();
          for (final secret in item.secrets) {
            expect(message, isNot(contains(secret)));
          }
          reader.expectActivity();

          await reader.letMessagesPass();
          await reader.invalidate();
          await reader.app.followLink(kind.address('R-unknown'));
          expect(await reader.unavailableMessage(), message);
          expectPrivate(reader);
        },
      );

      for (final (change, leave)
          in <(String, Future<void> Function(StatementApp))>[
            ('another account signs in', (app) => app.switchTo(accountB)),
            ('the account signs out', (app) => app.signOut()),
          ]) {
        for (final state in ['on a card', 'open', 'still being read']) {
          _activityTest('nothing $state survives when $change', (
            tester,
            reader,
          ) async {
            final item = _itemOf(kind);
            final boriss = _Item(
              kind,
              'b',
              owner: accountB,
              person: _nina,
              text: _ninasWords,
              note: _ninasNote,
            );
            reader.server.items.add(boriss);
            await reader.openWith(item);
            await reader.invalidate();
            expect(reader.dot, findsOneWidget);

            final gate = Completer<void>();
            switch (state) {
              case 'open':
                await reader.openItem(item);
              case 'still being read':
                final before = reader.reads(kind);
                reader.server.gate = gate;
                await reader.press(reader.label(kind.action));
                expect(reader.reads(kind), greaterThan(before));
                reader.server.gate = null;
            }

            // The dot must not wait for the next account's own summary.
            boriss.visible = false;
            await leave(reader.app);
            gate.complete();
            await reader.app.settle();
            expect(reader.dot, findsNothing);
            for (final only in [
              kind.label,
              kind.action,
              _reportNote,
              _whatYouWrote,
            ]) {
              expect(reader.label(only), findsNothing);
            }
            reader.expectNowhere(item.secrets);
            if (change == 'the account signs out') return;

            await reader.app.followLink(_activityPath);
            expect(
              find.text(_borisItem.title).hitTestable(),
              findsOneWidget,
              reason: 'Nothing covers the Activity of the next account',
            );
            reader.expectNowhere(item.secrets);
            boriss.visible = true;
            await reader.invalidate();
            reader
              ..expectCards(kind, 1)
              ..expectNowhere(item.secrets);
            expect(findWords(_nina.displayName), findsOneWidget);
          });
        }
      }

      for (final (situation, unrelated) in [
        ('the next item', _unrelated),
        (
          'the heading when no item follows',
          const <({String title, String at})>[],
        ),
      ]) {
        for (final opened in [false, true]) {
          _activityTest(
            'the keyboard focus moves to $situation when '
            '${opened ? 'the open one' : 'the focused card'} is lost',
            (tester, reader) async {
              final item = _itemOf(kind);
              reader.server.unrelated = unrelated;
              await reader.openWith(item);
              final action = reader.label(kind.action);
              final next = reader.itemAfter(action);
              expect(next == null, unrelated.isEmpty);
              if (opened) {
                await reader.focusAndEnter(action);
                expect(reader.words(item.text), findsWidgets);
                expect(labelHasPrimaryFocus(action), isFalse);
              } else {
                reader.focus(action);
                await tester.pump();
                expect(labelHasPrimaryFocus(action), isTrue);
              }

              item.visible = false;
              await reader.invalidate();
              reader
                ..expectCards(kind, 0)
                ..expectActivity()
                ..expectFocusOn(next);
            },
          );
        }
      }

      _activityTest('closing it returns the keyboard focus to its action', (
        tester,
        reader,
      ) async {
        final item = _itemOf(kind);
        await reader.openWith(item);
        final action = reader.label(kind.action);
        await reader.focusAndEnter(action);
        await reader.expectOpen(item);
        expect(labelHasPrimaryFocus(action), isFalse);

        await reader.closeItem(item);
        reader.expectActivity();
        expect(labelHasPrimaryFocus(action), isTrue);
      });

      for (final locale in [_en, _ru]) {
        _activityTest(
          'long names and texts are whole and every action works on a 375x667 '
          'phone, in ${locale.languageCode}',
          locale: locale,
          (tester, reader) async {
            const longName =
                'Maximiliana Konstantinopolskaya-Featherstonehaugh of the '
                'Northern Community Library';
            String long(String what) => List.generate(
              16,
              (line) => '$what $line: every table was checked with me.',
            ).join('\n');
            final item = _itemOf(kind)
              ..text = long('Line')
              ..note = long('Remark')
              ..visible = false;
            item.person = item.person.copyWith(displayName: longName);
            reader.app.peer.people[item.person.id] = item.person;
            reader.server.items.add(item);
            final data = [item.text, item.note, longName];

            /// [texts] are the catalog's, whole or joined by a dot.
            void expectCatalogCopy(Iterable<String> texts) {
              final copy = StatementCopy(locale);
              final raw = _catalog(locale).values.join('\n');
              bool known(String text) =>
                  copy.knows(text, data) || raw.contains(text);
              for (final text in texts) {
                expect(
                  known(text) || text.split(' · ').every(known),
                  isTrue,
                  reason: 'Not in the ${locale.languageCode} catalog: $text',
                );
              }
            }

            /// Every [text] on the screen is uncut and can be scrolled
            /// through from its top to its bottom.
            Future<void> expectWhole(String text, {bool open = false}) async {
              final target = find.byElementPredicate(
                (element) =>
                    findWords(text).evaluate().contains(element) &&
                    (!open ||
                        element
                                .findAncestorWidgetOfExactType<
                                  ActivityStreamView
                                >() ==
                            null),
              );
              expect(target, findsWidgets, reason: text);
              for (final element in target.evaluate().toList()) {
                final paragraph = element.renderObject! as RenderParagraph;
                expect(paragraph.didExceedMaxLines, isFalse, reason: text);
                for (final alignment in [0.0, 1.0]) {
                  await Scrollable.ensureVisible(element, alignment: alignment);
                  await tester.pump();
                  final rect =
                      paragraph.localToGlobal(Offset.zero) & paragraph.size;
                  expect(rect.left, greaterThanOrEqualTo(0));
                  expect(rect.right, lessThanOrEqualTo(smallPhone.width));
                  expect(
                    alignment == 0 ? rect.top : rect.bottom,
                    inInclusiveRange(0, smallPhone.height),
                    reason: text,
                  );
                }
              }
              expect(tester.takeException(), isNull);
            }

            Future<void> use(RegExp action) async {
              final target = reader.label(action);
              expect(target, findsOneWidget);
              await Scrollable.ensureVisible(
                tester.element(target),
                alignment: 0.5,
              );
              await tester.pump();
              expect(target.hitTestable(), findsOneWidget);
              await tester.tap(target);
              await reader.app.settle();
              expect(tester.takeException(), isNull);
            }

            await reader.open();
            final without = textsOnScreen(tester).toSet();
            item.visible = true;
            await reader.invalidate();
            reader.expectCards(kind, 1);
            expectCatalogCopy([
              for (final text in textsOnScreen(tester))
                // The counts of the page are not the card's.
                if (!without.contains(text) && !text.startsWith(RegExp(r'\d')))
                  text,
            ]);

            tester.view.physicalSize = smallPhone;
            await reader.app.settle();
            expect(tester.takeException(), isNull);
            await expectWhole(longName);
            if (kind == _Kind.review) await expectWhole(item.text);

            /// What is on the screen outside the list of Activity.
            List<String> outside() => [
              for (final element in find.byType(RichText).evaluate())
                if (element
                        .findAncestorWidgetOfExactType<ActivityStreamView>() ==
                    null)
                  if ((element.widget as RichText).text.toPlainText(
                        includePlaceholders: false,
                      )
                      case final text
                      when text.contains(RegExp(r'\p{L}', unicode: true)))
                    text,
            ];

            final chrome = outside();
            await use(kind.action);
            await reader.app.until(
              'it is open',
              () => outside().any((text) => text.contains(item.text)),
            );
            expectCatalogCopy(textsBeyond(outside(), chrome));
            await expectWhole(longName, open: true);
            await expectWhole(item.text, open: true);
            if (kind == _Kind.response) {
              await expectWhole(item.note, open: true);
              final before = outside();
              await use(_reportNote);
              expect(
                reader.app.peer.callsTo('statementResponseReport'),
                hasLength(1),
              );
              expectCatalogCopy(textsBeyond(outside(), before));
              await reader.letMessagesPass();
              await use(_close);
              expect(reader.label(_whatYouWrote), findsNothing);
            } else {
              await reader.app.goBack();
            }
            expect(reader.app.address, _activityPath);
            reader.expectCards(kind, 1);
          },
        );
      }
    });
  }
}
