// Feedback after a finished Request: the Activity card with the people who
// took part, the picker it opens, writing about one of them, and putting the
// card away for a while or for good.
//
// The whole app runs from its address to the server's answer and back to the
// screen; only the transport and the realtime source are faked. The fake
// server keeps the real one's rules: an action key counts once, a card is
// listed while somebody visible is left to write about, and every change is
// followed by a hint that names only the account.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';

import '../support/statement_activity_wire.dart';
import '../support/statement_app_harness.dart';
import '../support/statement_copy.dart';

const _en = Locale('en');
const _ru = Locale('ru');

const _cardId = 'N-feedback';
const _requestId = 'Brequest00001';
const _requestTitle = 'Move our community database';
const _otherRequest = (id: 'Brequest00002', title: 'Borrow a ladder');
const _words = 'Alex moved every table with me.\nTwice, at night.';

const _boris = Profile(id: 'Uboris0000001', displayName: 'Boris Lund');
const _clara = Profile(id: 'Uclara0000001', displayName: 'Clara Weiss');
const _dmitri = Profile(id: 'Udmitri000001', displayName: 'Dmitri Orlov');
const _elena = Profile(id: 'Uelena0000001', displayName: 'Elena Rossi');
const _five = [alex, _boris, _clara, _dmitri, _elena];

const _later = 'feedbackPromptLater';
const _dismiss = 'feedbackPromptDismiss';
const _undo = 'feedbackPromptUndo';
const _submit = 'statementSubmit';

/// In time the card comes between the first and the second.
const _unrelated = [
  (title: 'Zinc roof repair', at: '2026-12-20T12:00:00.000Z'),
  (title: 'Copper gate hinges', at: '2026-12-20T10:00:00.000Z'),
  (title: 'Pine floor sanding', at: '2026-12-20T09:00:00.000Z'),
];
const _nextAccountsItem = (
  title: 'Birch fence',
  at: '2026-12-20T08:00:00.000Z',
);

/// The English copy, by which the catalog's message is found in any language.
/// The label may hold the title of the Request or stand next to it.
final _label = RegExp(r'^Feedback( · \{\w+\})?$');
final _give = RegExp(r'^Give feedback$');
final _laterCopy = RegExp(r'^Later$');
final _dismissCopy = RegExp(r'^Dismiss$');
final _undoCopy = RegExp(r'^Undo$');
final _paused = RegExp(r'^Feedback paused for (3|\{\w+\}) days$');
final _write = RegExp(r'^Write$');
final _submitted = RegExp(r'^Pending review$');
final _close = RegExp(r'^Close$');
final _done = RegExp(r'^Done$');
final _send = RegExp(r'^Send for approval$');
final _cancel = RegExp(r'^Cancel$');
final _remove = RegExp(r'^Remove$');

final _unavailable = RegExp(
  "available|(couldn|can)['’]t (show|open)",
  caseSensitive: false,
);
final _failure = RegExp(
  "(couldn|can|wasn)['’]t|not (sent|saved)|failed|try again",
  caseSensitive: false,
);
final _notUndone = RegExp(
  "((couldn|can|wasn)['’]t|could not|cannot|too late|no longer).*undo",
  caseSensitive: false,
);

/// The two ways to put the card away.
enum _Away {
  later(_later),
  dismiss(_dismiss);

  const _Away(this.operation);

  final String operation;

  RegExp get copy => this == later ? _laterCopy : _dismissCopy;
}

/// Somebody who took part in the Request.
class _Peer {
  _Peer(this.person, {this.submitted = false});

  Profile person;
  bool submitted;

  /// Whether the account may see them now.
  bool visible = true;

  Map<String, Object?> get wire => {
    '__typename': 'v2_FeedbackPromptCollaborator',
    'userId': person.id,
    'displayName': person.displayName,
    'imageId': null,
    'submitted': submitted,
  };
}

/// The server's Activity and feedback prompt of [accountA].
class _Server {
  _Server(this._app) {
    _app.peer
      ..surroundings.addAll(
        activitySurroundings(
          rows: _rows,
          unread: (account) => _lists(account) ? 1 : 0,
        ),
      )
      ..answers.addAll({
        'feedbackPromptDetail': _detail,
        _later: (call) => _putAway(call, _later),
        _dismiss: (call) => _putAway(call, _dismiss),
        _undo: _takeBack,
        _submit: _accept,
        'statementSharedRequests': (_) => [
          for (final request in [
            _otherRequest,
            (id: _requestId, title: requestTitle),
          ])
            {
              '__typename': 'v2_StatementRequest',
              'id': request.id,
              'title': request.title,
            },
        ],
      })
      ..intercept = (request) {
        if (request.url.path.endsWith('/graphql') && request.body.isNotEmpty) {
          _record(jsonDecode(request.body) as Map<String, dynamic>);
        }
        return null;
      };
  }

  final StatementApp _app;
  final peers = <_Peer>[];
  String requestTitle = _requestTitle;

  /// Later or Dismiss is in force, chosen here or on another device.
  bool putAway = false;

  /// Whether the feed lists the card, if not by the server's own rule.
  bool? listed;

  /// What the picker is told, if not the same as the card.
  List<_Peer>? pickerPeers;
  bool refusesPicker = false;

  /// The window for taking a choice back has passed.
  bool undoExpired = false;

  /// Feedback mutations lose the connection before they are carried out.
  bool isUnreachable = false;

  /// Holds back the answers to feedback mutations, once set.
  Completer<void>? gate;

  /// Something changed that the account has not been told about yet.
  bool hasNews = false;

  /// Every root field of every mutation the client sent.
  final mutations = <String>[];

  final _actions = <String, ({String id, String operation})>{};
  final _undone = <String>{};

  void _record(Map<String, dynamic> body) {
    final operation = parseString(body['query'] as String).definitions
        .whereType<OperationDefinitionNode>()
        .singleWhere((op) => op.name?.value == body['operationName']);
    if (operation.type != OperationType.mutation) return;
    mutations.addAll([
      for (final field
          in operation.selectionSet.selections.whereType<FieldNode>())
        if (field.name.value != '__typename') field.name.value,
    ]);
  }

  /// Mutations other than noting what was seen, which any item causes.
  List<String> get writes => [
    for (final field in mutations)
      if (!field.startsWith('attentionMark')) field,
  ];

  List<_Peer> get _visible => [
    for (final peer in peers)
      if (peer.visible) peer,
  ];

  bool get _pending => _visible.any((peer) => !peer.submitted);

  bool _lists(String account) =>
      account == accountA.id && (listed ?? (!putAway && _pending));

  List<ActivityRow> _rows(String account) => [
    for (final other
        in account == accountA.id ? _unrelated : const [_nextAccountsItem])
      unrelatedActivityRow(title: other.title, at: other.at),
    if (_lists(account))
      feedbackReceiptRow(
        id: _cardId,
        requestId: _requestId,
        requestTitle: requestTitle,
        collaborators: [for (final peer in _visible) peer.wire],
        createdAt: '2026-12-20T11:00:00.000Z',
      ),
  ];

  /// Somebody else's card and an unknown one are refused alike.
  void _requireCard(StatementCall call) {
    if (call.account != accountA.id ||
        call.args['cardId'] != _cardId ||
        !_pending) {
      throw const PeerRejection(1002);
    }
  }

  Object? _detail(StatementCall call) {
    _requireCard(call);
    if (refusesPicker || !_lists(call.account)) {
      throw const PeerRejection(1002);
    }
    return {
      '__typename': 'v2_FeedbackPromptDetail',
      'collaborators': [
        for (final peer in pickerPeers ?? _visible) peer.wire,
      ],
    };
  }

  Future<Object?> _putAway(StatementCall call, String operation) async {
    await gate?.future;
    if (isUnreachable) connectionLost(call);
    _requireCard(call);
    final key = call.args['actionKey'];
    if (key is! String || key.trim().isEmpty) throw const PeerRejection(1001);
    // The same key is the same choice, even one that was undone since.
    if (_actions[key] case final previous?) {
      if (previous.operation != operation) throw const PeerRejection(1001);
      return previous.id;
    }
    if (putAway) throw const PeerRejection(1002);
    final id = 'action-${_actions.length + 1}';
    _actions[key] = (id: id, operation: operation);
    putAway = hasNews = true;
    return id;
  }

  Future<Object?> _takeBack(StatementCall call) async {
    await gate?.future;
    _requireCard(call);
    final id = call.args['actionId'];
    if (!_actions.values.any((action) => action.id == id)) {
      throw const PeerRejection(1002);
    }
    if (undoExpired) return false;
    if (!_undone.add('$id')) return !putAway;
    putAway = false;
    hasNews = true;
    return true;
  }

  Object? _accept(StatementCall call) {
    final about = peers.singleWhere(
      (peer) => peer.person.id == call.args['subjectId'],
    );
    // Only a statement linked to the Request of the card is progress on it.
    if (call.args['requestId'] == _requestId) {
      about.submitted = hasNews = true;
    }
    return receiptRow('9', subject: about.person);
  }
}

/// The part of [parent] on what covers Activity, on its topmost step.
class _OnSurface extends ChainedFinder {
  _OnSurface(super.parent);

  @override
  String get description =>
      '${parent.describeMatch(Plurality.many)} over Activity';

  @override
  Iterable<Element> filter(Iterable<Element> parentCandidates) =>
      parentCandidates.where((element) {
        final route = ModalRoute.of(element);
        return route != null && route.isCurrent && !route.isFirst;
      });
}

/// The part of [parent] on the page itself.
class _OnPage extends ChainedFinder {
  _OnPage(super.parent);

  @override
  String get description =>
      '${parent.describeMatch(Plurality.many)} in Activity';

  @override
  Iterable<Element> filter(Iterable<Element> parentCandidates) =>
      parentCandidates.where(
        (element) => ModalRoute.of(element)?.isFirst ?? false,
      );
}

/// The person who took part in the Request and now reads Activity.
class _Reader {
  _Reader(this.tester, this.app, {this.locale = _en}) : server = _Server(app);

  final WidgetTester tester;
  final StatementApp app;
  final Locale locale;
  final _Server server;

  Finder anywhere(RegExp english) => findMessage(english, locale);
  Finder onPage(RegExp english) => _OnPage(anywhere(english));
  Finder onSurface(RegExp english) => _OnSurface(anywhere(english));

  Finder get stack => find.byType(TenturaAvatarStack);
  Finder get field => _OnSurface(find.byType(EditableText));

  /// Opens Activity with a prompt about [people].
  Future<void> openWith(
    List<Profile> people, {
    Set<Profile> submitted = const {},
  }) async {
    server.peers.addAll([
      for (final person in people)
        _Peer(person, submitted: submitted.contains(person)),
    ]);
    await open();
    expectCard();
  }

  Future<void> open() => app.openAt(kPathInbox, locale: locale);

  _Peer peerOf(Profile person) =>
      server.peers.singleWhere((peer) => peer.person.id == person.id);

  /// Lets the app react, also to the hint that follows a change.
  Future<void> settle() async {
    await app.settle();
    if (!server.hasNews) return;
    server.hasNews = false;
    await invalidate();
  }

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

  /// Lets [time] pass on the clock of the app.
  Future<void> elapse(Duration time) async {
    const step = Duration(milliseconds: 250);
    for (var passed = Duration.zero; passed < time; passed += step) {
      await tester.pump(step);
    }
    await app.settle(rounds: 2);
  }

  Future<void> press(Finder target) async {
    expect(target, findsOneWidget);
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await settle();
  }

  Future<void> tapTwice(Finder target) async {
    expect(target, findsOneWidget);
    await tester.ensureVisible(target);
    await tester.pump();
    final at = tester.getCenter(target);
    await tester.tapAt(at);
    await tester.tapAt(at);
    await settle();
  }

  List<Map<String, Object?>> sent(String operation) => [
    for (final call in app.peer.callsTo(operation)) call.args,
  ];

  /// The one [operation] that was sent, with a usable key.
  Object? expectPutAwayOnce(String operation) {
    expect(sent(operation), [
      {
        'cardId': _cardId,
        'actionKey': isA<String>().having(
          (key) => key.trim(),
          'key',
          isNotEmpty,
        ),
      },
    ]);
    return sent(operation).single['actionKey'];
  }

  /// One card with its label, its Request and its three actions.
  void expectCard() {
    for (final part in [_label, _give, _laterCopy, _dismissCopy]) {
      expect(onPage(part), findsOneWidget, reason: part.pattern);
    }
    expect(_OnPage(findWords(server.requestTitle)), findsOneWidget);
    expect(stack, findsOneWidget);
  }

  void expectNoCard() {
    for (final part in [_label, _give, _laterCopy, _dismissCopy]) {
      expect(anywhere(part), findsNothing, reason: part.pattern);
    }
    expect(stack, findsNothing);
    expect(findWords(server.requestTitle), findsNothing);
  }

  /// The people whose faces the card shows, and the number behind them.
  void expectFaces(List<Profile> people, {String? overflow}) {
    final faces = tester.widgetList<TenturaAvatar>(
      find.descendant(of: stack, matching: find.byType(TenturaAvatar)),
    );
    expect(faces.map((face) => face.profile.id), [
      for (final person in people) person.id,
    ]);
    final numbers = find.descendant(
      of: stack,
      matching: find.textContaining('+'),
    );
    expect(
      [for (final text in tester.widgetList<Text>(numbers)) text.data],
      [?overflow],
    );
  }

  /// Opens the picker and checks which card it asked about.
  Future<void> openPicker() async {
    final before = sent('feedbackPromptDetail').length;
    await press(onPage(_give));
    final asked = sent('feedbackPromptDetail').skip(before);
    expect(asked, isNotEmpty, reason: 'The server knows who is left');
    expect(asked, everyElement({'cardId': _cardId}));
  }

  /// Exactly these people, one row each, with their state.
  void expectPicker(Map<Profile, bool> people) {
    final states = [
      for (final (copy, submitted) in [(_write, false), (_submitted, true)])
        for (final element in onSurface(copy).evaluate())
          (y: _y(element), submitted: submitted),
    ]..sort((a, b) => a.y.compareTo(b.y));
    final names = <({double y, String name})>[];
    for (final peer in server.peers) {
      final name = peer.person.displayName;
      final found = _OnSurface(findWords(name)).evaluate();
      expect(found.length, lessThanOrEqualTo(1), reason: 'Rows of $name');
      if (found.isNotEmpty) names.add((y: _y(found.single), name: name));
    }
    names.sort((a, b) => a.y.compareTo(b.y));
    expect(names, isNotEmpty, reason: 'The picker is open');
    expect(states, hasLength(names.length), reason: 'One state per person');
    expect(
      {
        for (final (index, row) in names.indexed)
          row.name: states[index].submitted,
      },
      {
        for (final MapEntry(:key, :value) in people.entries)
          key.displayName: value,
      },
    );
  }

  static double _y(Element element) {
    final box = element.renderObject! as RenderBox;
    return box.localToGlobal(box.size.center(Offset.zero)).dy;
  }

  void expectNoSurface() => expect(
    [
      for (final element in _OnSurface(find.byType(RichText)).evaluate())
        (element.widget as RichText).text.toPlainText(),
    ],
    isEmpty,
    reason: 'Nothing covers Activity',
  );

  /// Presses Write on the row of [person].
  Future<void> writeAbout(Profile person) async {
    final name = _OnSurface(findWords(person.displayName));
    expect(name, findsOneWidget);
    final y = _y(name.evaluate().single);
    final nearest = onSurface(_write).evaluate().toList()
      ..sort((a, b) => (_y(a) - y).abs().compareTo((_y(b) - y).abs()));
    expect(nearest, isNotEmpty);
    await press(find.byElementPredicate((e) => e == nearest.first));
    await app.until('the composer opens', () => field.evaluate().isNotEmpty);
  }

  Future<void> submitAbout(Profile person, {String text = _words}) async {
    await writeAbout(person);
    await tester.enterText(field, text);
    await tester.pump();
    await press(onSurface(_send));
    expect(field, findsNothing);
  }

  /// The Close of the picker: a text or an icon that is called so.
  Future<void> pressClose() async {
    final close = onSurface(_close);
    expect(close, findsWidgets);
    await tester.tap(close.last);
    await settle();
  }

  /// Activity is what the person sees and can use, in its usual order.
  void expectActivity() {
    expect(app.address, kPathInbox);
    expectNoSurface();
    for (final other in _unrelated) {
      expect(find.text(other.title).hitTestable(), findsOneWidget);
    }
    expect(order, [for (final other in _unrelated) other.title]);
  }

  List<String> get order => [
    for (final other in _unrelated)
      if (find.text(other.title).evaluate().isNotEmpty) other.title,
  ]..sort((a, b) => _titleY(a).compareTo(_titleY(b)));

  double _titleY(String title) => tester.getCenter(find.text(title)).dy;

  /// All that the page's counts add up to.
  int get counted => [
    for (final text in textsOnScreen(tester))
      if (RegExp(r'^\d+ (updates?|for you)\b').hasMatch(text))
        for (final number in RegExp(r'\d+').allMatches(text))
          int.parse(number[0]!),
  ].fold(0, (sum, count) => sum + count);

  void expectNowhere(Iterable<Profile> people) {
    final all = textsAnywhere(tester).join('\n');
    for (final person in people) {
      expect(all, isNot(contains(person.displayName)));
      expect(all, isNot(contains(person.id)));
    }
  }

  /// What [act] adds to the screen that reads as [meaning]: catalog copy, so
  /// nobody's name was filled in.
  Future<void> expectMessage(
    RegExp meaning,
    Future<void> Function() act,
  ) async {
    final before = textsOnScreen(tester);
    await act();
    final added = textsBeyond(
      textsOnScreen(tester),
      before,
    ).where(meaning.hasMatch).toList();
    expect(added, hasLength(1), reason: meaning.pattern);
    expect(_catalog(_en).values, contains(added.single));
  }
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
void _feedbackTest(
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

final _refreshes = <(String, Future<void> Function(_Reader))>[
  ('a realtime invalidation', (reader) => reader.invalidate()),
  ('the app resuming', (reader) => reader.resume()),
];

void main() {
  group('The feedback card', () {
    for (final (count, people, faces, overflow) in [
      ('one person', _five.take(1), 1, null),
      ('two people', _five.take(2), 2, null),
      ('five people', _five, 3, '+2'),
    ]) {
      _feedbackTest(
        'about $count shows the Request, their faces and three actions, once',
        (tester, reader) async {
          await reader.openWith([...people]);
          reader
            ..expectFaces([..._five.take(faces)], overflow: overflow)
            ..expectActivity();
          expect(reader.counted, _unrelated.length + 1);
          expect(reader.server.writes, isEmpty);
        },
      );
    }

    _feedbackTest('about nobody is neither shown nor counted', (
      tester,
      reader,
    ) async {
      await reader.open();
      final without = textsOnScreen(tester);
      expect(reader.counted, _unrelated.length);

      reader.server.listed = true;
      await reader.invalidate();
      expect(textsBeyond(textsOnScreen(tester), without), isEmpty);

      reader.server.peers.add(_Peer(alex));
      await reader.invalidate();
      reader.expectCard();

      reader.server.peers.clear();
      await reader.invalidate();
      reader
        ..expectNoCard()
        ..expectNowhere([alex])
        ..expectActivity();
      expect(textsBeyond(textsOnScreen(tester), without), isEmpty);
      expect(reader.counted, _unrelated.length);
    });
  });

  group('The picker', () {
    for (final people in [
      [alex],
      [alex, _boris],
    ]) {
      _feedbackTest(
        'opens for ${people.length} with a way to write about each',
        (tester, reader) async {
          await reader.openWith(people);
          await reader.openPicker();
          reader.expectPicker({for (final person in people) person: false});
          expect(reader.onSurface(_close), findsWidgets);
          expect(
            reader.onSurface(_done),
            findsNothing,
            reason: 'Nothing was written that could be done',
          );
        },
      );
    }

    _feedbackTest(
      'lists whom the server names now, not whom the card had',
      (tester, reader) async {
        await reader.openWith([alex, _boris, _clara]);
        // The card has not been told yet.
        reader.server.pickerPeers = [
          _Peer(alex, submitted: true),
          _Peer(_clara),
        ];
        await reader.openPicker();
        reader.expectPicker({alex: true, _clara: false});
        expect(
          _OnSurface(findWords(_boris.displayName)),
          findsNothing,
        );
      },
    );

    _feedbackTest(
      'does not open when the server refuses it, and a general message says so',
      (tester, reader) async {
        await reader.openWith([alex, _boris]);
        reader.server.refusesPicker = true;
        await reader.expectMessage(_unavailable, reader.openPicker);
        reader.expectActivity();
        expect(reader.server.writes, isEmpty);
      },
    );

    for (final (way, close) in <(String, Future<void> Function(_Reader))>[
      ('its Close', (reader) => reader.pressClose()),
      ('Back', (reader) => reader.app.goBack()),
    ]) {
      for (final submitted in [
        <Profile>{},
        // Work in progress may offer Done in place of Close.
        if (way == 'Back') {alex},
      ]) {
        _feedbackTest(
          'left by $way after ${submitted.length} submissions sends nothing '
          'and keeps the card',
          (tester, reader) async {
            await reader.openWith([alex, _boris], submitted: submitted);
            await reader.openPicker();
            reader.expectPicker({
              alex: submitted.contains(alex),
              _boris: false,
            });

            await close(reader);
            reader
              ..expectActivity()
              ..expectCard();
            await reader.invalidate();
            reader.expectCard();
            expect(reader.server.writes, isEmpty);
          },
        );
      }
    }
  });

  group('Writing about a person', () {
    _feedbackTest(
      'starts with the Request of the card and sends the exact words once',
      (tester, reader) async {
        await reader.openWith([alex, _boris]);
        await reader.openPicker();
        await reader.writeAbout(alex);
        expect(
          _OnSurface(findWords('Write about ${alex.displayName}')),
          findsOneWidget,
        );
        expect(_OnSurface(findWords(_requestTitle)), findsOneWidget);
        expect(reader.onSurface(_remove), findsOneWidget);
        expect(reader.server.writes, isEmpty);

        await tester.enterText(reader.field, _words);
        await tester.pump();
        await reader.press(reader.onSurface(_send));
        expect(reader.sent(_submit), [
          {
            'subjectId': alex.id,
            'text': _words,
            'requestId': _requestId,
            'submissionKey': isA<String>().having(
              (key) => key.trim(),
              'key',
              isNotEmpty,
            ),
          },
        ]);
      },
    );

    _feedbackTest(
      'can be cancelled, which sends nothing and returns to the picker',
      (tester, reader) async {
        await reader.openWith([alex, _boris]);
        await reader.openPicker();
        await reader.writeAbout(alex);
        await reader.press(reader.onSurface(_cancel));
        expect(reader.field, findsNothing);
        reader.expectPicker({alex: false, _boris: false});
        expect(reader.server.writes, isEmpty);
      },
    );

    _feedbackTest(
      'without the Request is possible and is no progress on the card',
      (tester, reader) async {
        await reader.openWith([alex, _boris]);
        await reader.openPicker();
        await reader.writeAbout(alex);
        await reader.press(reader.onSurface(_remove));
        await tester.enterText(reader.field, _words);
        await tester.pump();
        await reader.press(reader.onSurface(_send));
        expect(reader.sent(_submit).single['requestId'], isNull);
        reader.expectPicker({alex: false, _boris: false});
      },
    );
  });

  _feedbackTest(
    'A statement being written survives its card, put away on another device',
    (tester, reader) async {
      await reader.openWith([alex, _boris]);
      await reader.openPicker();
      await reader.writeAbout(alex);
      await tester.enterText(reader.field, _words);
      await tester.pump();

      reader.server.putAway = true;
      await reader.invalidate();
      expect(find.text(_words), findsOneWidget);

      await reader.press(reader.onSurface(_send));
      expect(reader.sent(_submit).single['text'], _words);
      expect(findWords('Your statement was submitted.'), findsOneWidget);
      reader
        ..expectNoCard()
        ..expectActivity();
    },
  );

  group('After writing about one of two people', () {
    Future<void> writeAboutAlex(_Reader reader) async {
      await reader.openWith([alex, _boris]);
      await reader.openPicker();
      await reader.submitAbout(alex);
      reader.expectPicker({alex: true, _boris: false});
      expect(reader.onSurface(_done), findsOneWidget);
      expect(reader.onSurface(_laterCopy), findsOneWidget);
      expect(reader.server.writes, [_submit]);
    }

    _feedbackTest('Done dismisses the card', (tester, reader) async {
      await writeAboutAlex(reader);
      await reader.tapTwice(reader.onSurface(_done));
      reader
        ..expectPutAwayOnce(_dismiss)
        ..expectActivity()
        ..expectNoCard();
      expect(reader.server.writes, [_submit, _dismiss]);
    });

    _feedbackTest('Later keeps the progress until the card returns', (
      tester,
      reader,
    ) async {
      await writeAboutAlex(reader);
      await reader.tapTwice(reader.onSurface(_laterCopy));
      reader
        ..expectPutAwayOnce(_later)
        ..expectActivity();
      expect(reader.anywhere(_give), findsNothing);
      expect(reader.server.writes, [_submit, _later]);

      // The offer to undo is over; then the server lists the card again.
      await reader.elapse(const Duration(seconds: 15));
      reader.server.putAway = false;
      await reader.resume();
      reader.expectCard();
      await reader.openPicker();
      reader.expectPicker({alex: true, _boris: false});
    });

    _feedbackTest('writing about the other one ends the prompt', (
      tester,
      reader,
    ) async {
      await writeAboutAlex(reader);
      await reader.submitAbout(_boris, text: 'Boris labelled the backups.');
      expect(
        [for (final args in reader.sent(_submit)) args['subjectId']],
        [alex.id, _boris.id],
      );
      reader
        ..expectActivity()
        ..expectNoCard()
        ..expectNowhere([alex, _boris]);
      expect(reader.server.writes, [_submit, _submit]);
    });
  });

  for (final away in _Away.values) {
    group('${away == _Away.later ? 'Later' : 'Dismiss'} on the card', () {
      void expectAway(_Reader reader) {
        expect(reader.anywhere(_give), findsNothing);
        expect(reader.anywhere(_laterCopy), findsNothing);
        expect(reader.anywhere(_dismissCopy), findsNothing);
        expect(reader.stack, findsNothing);
        expect(
          reader.anywhere(_paused),
          away == _Away.later ? findsOneWidget : findsNothing,
        );
        expect(reader.anywhere(_undoCopy).hitTestable(), findsOneWidget);
        reader.expectActivity();
      }

      void expectSettled(_Reader reader) {
        reader
          ..expectNoCard()
          ..expectActivity();
        expect(reader.anywhere(_paused), findsNothing);
        expect(reader.anywhere(_undoCopy), findsNothing);
      }

      _feedbackTest(
        'puts it away, and Undo brings it back with its progress, each time',
        (tester, reader) async {
          await reader.openWith([alex, _boris], submitted: {alex});
          await reader.press(reader.onPage(away.copy));
          final firstKey = reader.expectPutAwayOnce(away.operation);
          expectAway(reader);

          await reader.elapse(const Duration(seconds: 5));
          expectAway(reader);
          await reader.press(reader.anywhere(_undoCopy));
          expect(reader.sent(_undo), [
            {'cardId': _cardId, 'actionId': 'action-1'},
          ]);
          reader
            ..expectCard()
            ..expectActivity();
          expect(reader.anywhere(_paused), findsNothing);
          expect(reader.anywhere(_undoCopy), findsNothing);
          await reader.openPicker();
          reader.expectPicker({alex: true, _boris: false});
          await reader.app.goBack();

          // The same choice again is a new one for the server.
          await reader.press(reader.onPage(away.copy));
          expect(reader.sent(away.operation), hasLength(2));
          expect(
            reader.sent(away.operation).last['actionKey'],
            isNot(firstKey),
          );
          expectAway(reader);
          await reader.press(reader.anywhere(_undoCopy));
          expect(reader.sent(_undo).last, {
            'cardId': _cardId,
            'actionId': 'action-2',
          });
          reader.expectCard();
        },
      );

      _feedbackTest(
        'can no longer be undone after ten seconds, and stays in force',
        (tester, reader) async {
          await reader.openWith([alex, _boris]);
          await reader.press(reader.onPage(away.copy));
          expectAway(reader);
          await reader.elapse(const Duration(seconds: 12));
          expectSettled(reader);
          for (final (_, refresh) in _refreshes) {
            await refresh(reader);
            expectSettled(reader);
          }
          expect(reader.server.writes, [away.operation]);
        },
      );

      _feedbackTest(
        'stays in force when the server no longer undoes it, and a message '
        'says so',
        (tester, reader) async {
          await reader.openWith([alex, _boris]);
          await reader.press(reader.onPage(away.copy));
          reader.server.undoExpired = true;
          await reader.expectMessage(
            _notUndone,
            () => reader.press(reader.anywhere(_undoCopy)),
          );
          expect(reader.sent(_undo), hasLength(1));
          expect(reader.anywhere(_give), findsNothing);
          await reader.elapse(const Duration(seconds: 15));
          await reader.invalidate();
          expectSettled(reader);
        },
      );

      _feedbackTest('twice in quick succession is sent once, as is its Undo', (
        tester,
        reader,
      ) async {
        await reader.openWith([alex, _boris]);
        Future<void> hurry(Finder Function() target, String operation) async {
          final gate = reader.server.gate = Completer<void>();
          await reader.tapTwice(target());
          // It may be gone or disabled while the answer is awaited.
          if (target().hitTestable().evaluate().isNotEmpty) {
            await tester.tap(target());
            await reader.settle();
          }
          expect(reader.sent(operation), hasLength(1));
          reader.server.gate = null;
          gate.complete();
          await reader.settle();
          expect(reader.sent(operation), hasLength(1));
        }

        await hurry(() => reader.onPage(away.copy), away.operation);
        expectAway(reader);
        await hurry(() => reader.anywhere(_undoCopy), _undo);
        reader
          ..expectCard()
          ..expectActivity();
        expect(reader.server.writes, [away.operation, _undo]);
      });

      _feedbackTest(
        'that loses the connection keeps the card and repeats the same choice '
        'only on request',
        (tester, reader) async {
          await reader.openWith([alex, _boris]);
          reader.server.isUnreachable = true;
          await reader.expectMessage(
            _failure,
            () => reader.press(reader.onPage(away.copy)),
          );
          reader.expectCard();
          final key = reader.expectPutAwayOnce(away.operation);
          expect(reader.anywhere(_paused), findsNothing);

          reader.server.isUnreachable = false;
          await reader.elapse(const Duration(seconds: 15));
          await reader.invalidate();
          await reader.resume();
          expect(reader.sent(away.operation), hasLength(1));
          reader.expectCard();

          await reader.press(reader.onPage(away.copy));
          expect(
            [for (final args in reader.sent(away.operation)) args['actionKey']],
            [key, key],
          );
          expectAway(reader);
        },
      );

      _feedbackTest(
        'after a lost connection is a new choice once the card has been away',
        (tester, reader) async {
          await reader.openWith([alex, _boris]);
          reader.server.isUnreachable = true;
          await reader.press(reader.onPage(away.copy));
          final lostKey = reader.expectPutAwayOnce(away.operation);
          reader.server.isUnreachable = false;

          reader.server.putAway = true;
          await reader.invalidate();
          reader.expectNoCard();
          reader.server.putAway = false;
          await reader.invalidate();
          reader.expectCard();

          await reader.press(reader.onPage(away.copy));
          expect(
            reader.sent(away.operation).last['actionKey'],
            isNot(lostKey),
          );
          expectAway(reader);
        },
      );
    });
  }

  for (final (trigger, refresh) in _refreshes) {
    group('After $trigger', () {
      for (final opened in [false, true]) {
        _feedbackTest(
          'a card put away on another device goes'
          '${opened ? ' with its open picker' : ''} and returns with the '
          'progress made there',
          (tester, reader) async {
            await reader.openWith([alex, _boris]);
            if (opened) {
              await reader.openPicker();
              reader.expectPicker({alex: false, _boris: false});
            }

            reader.server.putAway = true;
            await refresh(reader);
            reader
              ..expectNoCard()
              ..expectActivity()
              ..expectNowhere([alex, _boris]);
            expect(reader.anywhere(_undoCopy), findsNothing);

            reader.server.putAway = false;
            reader.peerOf(alex).submitted = true;
            await refresh(reader);
            reader
              ..expectCard()
              ..expectActivity();
            await reader.openPicker();
            reader.expectPicker({alex: true, _boris: false});
            expect(reader.server.writes, isEmpty);
          },
        );
      }

      _feedbackTest(
        'a person who is hidden now leaves the picker, the faces and the '
        'number, and the last one takes the card along',
        (tester, reader) async {
          await reader.openWith(_five);
          reader.expectFaces([alex, _boris, _clara], overflow: '+2');
          await reader.openPicker();
          reader.expectPicker({for (final person in _five) person: false});

          reader.peerOf(_boris).visible = false;
          await refresh(reader);
          reader
            ..expectPicker({
              alex: false,
              _clara: false,
              _dmitri: false,
              _elena: false,
            })
            ..expectFaces([alex, _clara, _dmitri], overflow: '+1')
            ..expectNowhere([_boris]);

          for (final person in [_dmitri, _elena]) {
            reader.peerOf(person).visible = false;
          }
          await refresh(reader);
          reader
            ..expectPicker({alex: false, _clara: false})
            ..expectFaces([alex, _clara])
            ..expectNowhere([_boris, _dmitri, _elena]);

          for (final peer in reader.server.peers) {
            peer.visible = false;
          }
          await refresh(reader);
          reader
            ..expectNoCard()
            ..expectActivity()
            ..expectNowhere(_five);
          expect(reader.counted, _unrelated.length);
          expect(reader.server.writes, isEmpty);
        },
      );
    });
  }

  group('When another account signs in, nothing remains of', () {
    for (final (state, reach)
        in <(String, Future<void> Function(_Reader, Completer<void>))>[
          ('the card', (_, _) async {}),
          ('the open picker', (reader, _) => reader.openPicker()),
          (
            'the Undo of a paused card',
            (reader, _) => reader.press(reader.onPage(_laterCopy)),
          ),
          (
            'the Undo of a dismissed card',
            (reader, _) => reader.press(reader.onPage(_dismissCopy)),
          ),
          (
            'a choice still being sent',
            (reader, gate) async {
              reader.server.gate = gate;
              await reader.press(reader.onPage(_laterCopy));
              expect(reader.sent(_later), hasLength(1));
            },
          ),
        ]) {
      _feedbackTest(state, (tester, reader) async {
        await reader.openWith([alex, _boris]);
        final gate = Completer<void>();
        await reach(reader, gate);
        final sent = reader.server.writes;

        void expectNothing() {
          for (final part in [
            _label,
            _give,
            _paused,
            _undoCopy,
            _write,
            _laterCopy,
          ]) {
            expect(reader.anywhere(part), findsNothing, reason: part.pattern);
          }
          expect(findWords(_requestTitle), findsNothing);
          reader.expectNowhere([alex, _boris]);
        }

        await reader.app.switchTo(accountB);
        gate.complete();
        await reader.app.settle();
        expectNothing();
        await reader.app.followLink(kPathInbox);
        expect(
          find.text(_nextAccountsItem.title).hitTestable(),
          findsOneWidget,
          reason: 'Nothing covers the Activity of the next account',
        );
        expectNothing();
        expect(reader.server.writes, sent);
      });
    }
  });

  _feedbackTest(
    'Feedback from start to end changes no closure, settlement, review or '
    'trust, and moves no other item',
    (tester, reader) async {
      await reader.openWith([alex, _boris]);
      reader.expectActivity();
      await reader.openPicker();
      await reader.app.goBack();
      reader.expectActivity();
      for (final away in _Away.values) {
        await reader.press(reader.onPage(away.copy));
        reader.expectActivity();
        await reader.press(reader.anywhere(_undoCopy));
        reader
          ..expectCard()
          ..expectActivity();
      }
      await reader.openPicker();
      await reader.submitAbout(alex);
      await reader.app.goBack();
      reader
        ..expectCard()
        ..expectActivity();
      expect(reader.server.writes, [_later, _undo, _dismiss, _undo, _submit]);
    },
  );

  for (final locale in [_en, _ru]) {
    _feedbackTest(
      'Long names and titles are whole and every action works on a 375x667 '
      'phone, in ${locale.languageCode}',
      locale: locale,
      (tester, reader) async {
        final longAlex = alex.copyWith(
          displayName:
              'Maximiliana Konstantinopolskaya-Featherstonehaugh of the '
              'Northern Community Library',
        );
        final longBoris = _boris.copyWith(
          displayName:
              'Бартоломей Александрович Преображенский-Воскресенский из '
              'городской мастерской',
        );
        reader.server
          ..requestTitle =
              'Перенести базу данных нашей районной библиотеки на новый '
              'сервер и проверить каждую резервную копию вместе с соседями'
          ..peers.addAll([_Peer(longAlex), _Peer(longBoris)]);
        await reader.open();
        tester.view.physicalSize = smallPhone;
        await reader.app.settle();
        expect(tester.takeException(), isNull);

        /// The one [target] is uncut, inside the screen, and can be scrolled
        /// through from its top to its bottom.
        Future<void> expectWhole(Finder target, {bool isCopy = true}) async {
          expect(target, findsOneWidget);
          final element = target.evaluate().single;
          final paragraph = element.renderObject! as RenderParagraph;
          final text = paragraph.text.toPlainText();
          expect(paragraph.didExceedMaxLines, isFalse, reason: text);
          if (isCopy && locale == _ru) {
            expect(text, matches(RegExp('[а-яё]', caseSensitive: false)));
          }
          for (final alignment in [0.0, 1.0]) {
            await Scrollable.ensureVisible(element, alignment: alignment);
            await tester.pump();
            final rect = paragraph.localToGlobal(Offset.zero) & paragraph.size;
            expect(rect.left, greaterThanOrEqualTo(0), reason: text);
            expect(
              rect.right,
              lessThanOrEqualTo(smallPhone.width),
              reason: text,
            );
            expect(
              alignment == 0 ? rect.top : rect.bottom,
              inInclusiveRange(0, smallPhone.height),
              reason: text,
            );
          }
          expect(tester.takeException(), isNull);
        }

        Future<void> use(Finder target) async {
          await expectWhole(target);
          await Scrollable.ensureVisible(
            target.evaluate().single,
            alignment: 0.5,
          );
          await tester.pump();
          expect(target.hitTestable(), findsOneWidget);
          await tester.tap(target);
          await reader.settle();
          expect(tester.takeException(), isNull);
        }

        Future<void> expectWholeCard() async {
          await expectWhole(reader.onPage(_label));
          await expectWhole(
            _OnPage(findWords(reader.server.requestTitle)),
            isCopy: false,
          );
          for (final action in [_give, _laterCopy, _dismissCopy]) {
            await expectWhole(reader.onPage(action));
          }
        }

        Future<void> expectWholeNames() async {
          for (final person in [longAlex, longBoris]) {
            await expectWhole(
              _OnSurface(findWords(person.displayName)),
              isCopy: false,
            );
          }
        }

        await expectWholeCard();
        await use(reader.onPage(_give));
        reader.expectPicker({longAlex: false, longBoris: false});
        await expectWholeNames();
        await reader.writeAbout(longAlex);
        expect(tester.takeException(), isNull);
        await reader.press(reader.onSurface(_cancel));
        await reader.pressClose();
        reader.expectNoSurface();

        reader.peerOf(longAlex).submitted = true;
        await reader.invalidate();
        await use(reader.onPage(_give));
        reader.expectPicker({longAlex: true, longBoris: false});
        await expectWholeNames();
        for (final part in [_write, _submitted, _done]) {
          await expectWhole(reader.onSurface(part));
        }
        await use(reader.onSurface(_laterCopy));
        reader.expectNoSurface();
        await expectWhole(reader.anywhere(_paused));
        await use(reader.anywhere(_undoCopy));

        await expectWholeCard();
        await use(reader.onPage(_dismissCopy));
        await use(reader.anywhere(_undoCopy));
        await expectWholeCard();
        await use(reader.onPage(_laterCopy));
        await expectWhole(reader.anywhere(_paused));
        expect(reader.server.writes, [
          _later,
          _undo,
          _dismiss,
          _undo,
          _later,
        ]);
      },
    );
  }
}

/// The feedback card driver for cross-surface journeys.
typedef FeedbackReader = _Reader;
