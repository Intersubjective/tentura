// Reviewing what somebody wrote about me: reading all of it, approving or
// declining it, and the note to its author that may go with the decision.
//
// The whole app runs from its Activity to the server's answer and back to the
// screen; only the transport and the realtime source are faked. The review is
// the route on top of Activity: a sheet, a dialog or a page. Its steps may
// share that route or have their own.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/components/tentura_confirm_dialog.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../support/a11y_spoken.dart';
import '../support/keyboard_focus.dart';
import '../support/statement_activity_wire.dart';
import '../support/statement_app_harness.dart';
import '../support/statement_copy.dart';

const _en = Locale('en');
const _ru = Locale('ru');

/// The author, by the name that the expected copy repeats.
const _maria = Profile(id: 'Umaria0000001', displayName: 'Maria');

/// What the card was given, what the server has by the time the review is
/// opened, and what the author makes of it later.
const _cardWords = 'Vera moved our database.';
const _words =
    'Vera moved our database to a new server.\n'
    'Then she checked every backup.\n'
    'Nothing was lost.';
const _changedWords =
    'Vera moved our library catalogue.\n'
    'The backups were checked by Alex.';

const _note = 'I only checked the backups.\nCould you  change that?';
const _otherNote = 'Thank you for remembering this!';
const _blankNote = '  \n \n ';

const _request = (id: 'Brequest00001', title: 'Catalogue migration');

const _title = 'Publish this statement?';
const _addNote = 'Add a note to Maria (optional)';
const _audience =
    'The author will be notified of approval or decline. '
    'People who can see you both may see this on your profile, in search and '
    'when forwarding Requests, including via connected apps.';
const _hasChanged = 'This statement has changed. Check the current wording.';
const _reported = 'Thank you. Your report was sent.';

/// The same copy as the English catalog spells it, to find it in any language.
final _titleCopy = RegExp(r'^Publish this statement\?$');
final _addNoteCopy = RegExp(r'^Add a note to \{\w+\} \(optional\)$');
final _audienceCopy = RegExp(
  r'^The author will be notified of approval or decline\. '
  r'People who can see you both .* including via connected apps\.$',
);
final _review = RegExp(r'^Review$');
final _related = RegExp(r'^Related Requests$');
final _report = RegExp(r'^Report statement$');
final _done = RegExp(r'^Done$');
final _cancel = RegExp(r'^Cancel$');
final _back = RegExp(r'^Back$');
final _edit = RegExp(r'\bEdit\b');

/// "Only Maria receives this note", in whatever words.
final _onlyMaria = RegExp(
  r'\bonly Maria\b.*\b(receives?|gets?|sees?|reads?)\b',
  caseSensitive: false,
);
final _failure = RegExp(
  "(couldn|can|wasn)['’]t|not sent|failed|try again",
  caseSensitive: false,
);

const _unrelated = [
  (title: 'Zinc roof repair', at: '2026-12-20T12:00:00.000Z'),
  (title: 'Copper gate hinges', at: '2026-12-20T10:00:00.000Z'),
];

enum _Decision {
  approved(r'^Approve$', r'^Approve and send note$'),
  declined(r'^Decline$', r'^Decline and send note$');

  const _Decision(this._action, this._confirm);

  final String _action;
  final String _confirm;

  RegExp get action => RegExp(_action);
  RegExp get confirm => RegExp(_confirm);
  _Decision get other => values[1 - index];
}

/// The one statement about the account, and the server's rules for it.
class _Server {
  _Server(this._app) {
    _app.peer
      ..people[_maria.id] = _maria
      ..surroundings.addAll(
        activitySurroundings(rows: _rows, unread: (id) => _lists(id) ? 1 : 0),
      )
      ..answers.addAll({
        'statementReviewList': (call) => [
          if (_shows(call.account)) _row,
        ],
        'statementReviewDetail': (call) async {
          final found =
              _shows(call.account) && call.args['revisionId'] == revisionId;
          final row = _row;
          await readGate?.future;
          return found ? row : throw const PeerRejection(1002);
        },
        'statementDecide': _decide,
      });
  }

  final StatementApp _app;

  String revisionId = 'R-a';
  String text = _cardWords;
  String? requestId;
  String? requestTitle;
  String? decision;

  /// Whether the server lets the account see the statement.
  bool visible = true;

  /// Whether the author has withdrawn it.
  bool withdrawn = false;

  /// Hold back the answers to detail reads and to decisions, once set.
  Completer<void>? readGate;
  Completer<void>? decideGate;

  /// The author replaces the wording.
  void revise() {
    revisionId = 'R-b';
    text = _changedWords;
  }

  bool _shows(String account) =>
      account == accountA.id && visible && !withdrawn;

  bool _lists(String account) => _shows(account) && decision == null;

  Map<String, Object?> get _row => {
    ...reviewRow('a', text: text, decision: decision),
    'revisionId': revisionId,
    'requestId': requestId,
    'requestTitle': requestTitle,
  };

  Future<Object?> _decide(StatementCall call) async {
    await decideGate?.future;
    if (!visible) throw const PeerRejection(1002);
    if (withdrawn || call.args['revisionId'] != revisionId) {
      throw const PeerRejection(1008);
    }
    decision = call.args['decision']! as String;
    return true;
  }

  List<ActivityRow> _rows(String account) => [
    for (final other in _unrelated)
      unrelatedActivityRow(title: other.title, at: other.at),
    if (_lists(account))
      statementReceiptRow(
        id: 'N-$revisionId',
        revisionId: revisionId,
        eventType: 'statementReviewRequested',
        presentationKey: 'statement_review_requested',
        title: 'Ready for review',
        body: 'Something in Activity is waiting for your review',
        address: '$kPathInbox?statementReview=$revisionId',
        createdAt: '2026-12-20T11:00:00.000Z',
      ),
  ];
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

/// The person the statement is about, in Activity.
class _Subject {
  _Subject(this.tester, this.app, {this.locale = _en}) : server = _Server(app);

  final WidgetTester tester;
  final StatementApp app;
  final Locale locale;
  final _Server server;

  Finder on(Finder parent) => _OnSurface(parent);
  Finder label(RegExp english) => on(findMessage(english, locale));
  Finder words(String text) => on(findWords(text));
  Finder get field => on(find.byType(EditableText));
  Finder get prompt => find.byType(TenturaConfirmDialog);

  /// The action of the card.
  Finder get reviewAction => find.byElementPredicate(
    (element) =>
        element.widget is RichText &&
        findMessage(_review, locale).evaluate().contains(element) &&
        (ModalRoute.of(element)?.isFirst ?? false),
  );

  /// The icon that closes the review; only its tooltip names it.
  Finder get closeControl => on(
    find.descendant(
      of: find.byTooltip(lookupL10n(locale).buttonClose),
      matching: find.byType(IconButton),
    ),
  );

  String get draft => tester.widget<EditableText>(field).controller.text;

  List<String> get surfaceTexts => [
    for (final element in on(find.byType(RichText)).evaluate())
      if ((element.widget as RichText).text.toPlainText(
            includePlaceholders: false,
          )
          case final text when text.contains(RegExp(r'\p{L}', unicode: true)))
        text,
  ];

  /// What a person sees, not what is covered.
  List<String> get visibleTexts => [
    for (final element in find.byType(RichText).hitTestable().evaluate())
      (element.widget as RichText).text.toPlainText(
        includePlaceholders: false,
      ),
  ];

  /// The arguments of every decision sent so far.
  List<Map<String, Object?>> get decisions => [
    for (final call in app.peer.callsTo('statementDecide')) call.args,
  ];

  /// Exactly these decisions were sent. The server takes an absent note and
  /// a null one alike.
  void expectSent(List<(String, _Decision, String?)> sent) {
    expect(
      [
        for (final args in decisions) {'note': null, ...args},
      ],
      [
        for (final (revisionId, decision, note) in sent)
          {'revisionId': revisionId, 'decision': decision.name, 'note': note},
      ],
    );
  }

  Future<void> press(Finder target) async {
    expect(target, findsOneWidget);
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await app.settle();
  }

  Future<void> key(LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await app.settle();
  }

  /// Presses Enter on the card's action, as a keyboard user does.
  Future<void> enterReview() async {
    expect(reviewAction, findsOneWidget);
    Focus.of(tester.element(reviewAction)).requestFocus();
    await tester.pump();
    expect(labelHasPrimaryFocus(reviewAction), isTrue);
    await key(LogicalKeyboardKey.enter);
  }

  /// Opens Activity, and from its card the review.
  Future<void> openReview() async {
    await openActivity();
    server.text = _words;
    await enterReview();
    await untilReview();
  }

  Future<void> openActivity() async {
    await app.openAt(kPathInbox, locale: locale);
    expect(reviewAction, findsOneWidget);
    expect(surfaceTexts, isEmpty);
  }

  Future<void> untilReview() => app.until(
    'the full review is open',
    () => label(_titleCopy).evaluate().isNotEmpty,
  );

  /// The full review with both decisions, and [note] if there is one.
  void expectReview({String text = _words, String? note}) {
    expect(label(_titleCopy), findsOneWidget);
    expect(words(text), findsOneWidget);
    if (note != null) expect(words(note), findsOneWidget);
    for (final decision in _Decision.values) {
      expect(label(decision.action), findsOneWidget);
      expect(label(decision.confirm), findsNothing);
    }
    expect(field, findsNothing);
  }

  /// Nothing covers Activity, whose other items are as they were.
  void expectActivity({required bool card}) {
    expect(surfaceTexts, isEmpty);
    expect(prompt, findsNothing);
    expect(app.address, kPathInbox);
    for (final other in _unrelated) {
      expect(find.text(other.title).hitTestable(), findsOneWidget);
    }
    expect(reviewAction, card ? findsOneWidget : findsNothing);
  }

  void expectNowhere(Iterable<String> texts) {
    final all = textsAnywhere(tester).join('\n');
    for (final text in texts) {
      for (final line in text.split('\n')) {
        expect(all, isNot(contains(line)));
      }
    }
  }

  /// Opens the editor of a new note, or of the one the review shows.
  Future<void> openEditor({String? note}) async {
    if (note == null) {
      await press(label(_addNoteCopy));
    } else {
      final edit = label(_edit);
      await press(edit.evaluate().isEmpty ? words(note) : edit);
    }
    expect(field, findsOneWidget, reason: 'The note can be written');
  }

  Future<void> type(String text) async {
    await tester.enterText(field, text);
    await tester.pump();
  }

  /// Writes [text] and returns to the review.
  Future<void> writeNote(String text) async {
    await openEditor();
    await type(text);
    await press(label(_done));
    await untilReview();
  }

  /// Chooses [decision] on a review with a note.
  Future<void> openConfirmation(_Decision decision) async {
    await press(label(decision.action));
    expect(label(decision.confirm), findsOneWidget);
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

  bool isFocused(Finder target) =>
      labelHasPrimaryFocus(target) || ownsPrimaryFocus(target);

  /// Presses Tab until [target] has the focus.
  Future<void> tabTo(Finder Function() target) async {
    for (var stop = 0; stop < 25; stop++) {
      if (target().evaluate().isNotEmpty && isFocused(target())) return;
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    fail('Tab never reaches ${target()}');
  }
}

/// Declares a test of the review, with a screen reader on.
void _reviewTest(
  String description,
  Future<void> Function(WidgetTester tester, _Subject subject) body, {
  Locale locale = _en,
}) => statementTest(description, (tester, app) async {
  final semantics = tester.ensureSemantics();
  try {
    await body(tester, _Subject(tester, app, locale: locale));
  } finally {
    semantics.dispose();
  }
});

void main() {
  group('The full review', () {
    _reviewTest(
      'shows the author and the complete wording of that moment, not that of '
      'the card, with every action',
      (tester, subject) async {
        await subject.openActivity();
        expect(findWords(_cardWords), findsOneWidget);
        final before = subject.app.peer.callsTo('statementReviewDetail').length;

        subject.server.text = _words;
        await subject.enterReview();
        await subject.untilReview();
        expect(
          [
            for (final call
                in subject.app.peer
                    .callsTo('statementReviewDetail')
                    .skip(before))
              call.args,
          ],
          [
            {'revisionId': 'R-a'},
          ],
        );
        subject.expectReview();
        expect(subject.words(_cardWords), findsNothing);
        for (final text in [_title, 'Maria', 'Wrote about you', _addNote]) {
          expect(
            subject.on(find.text(text, findRichText: true)),
            findsOneWidget,
            reason: text,
          );
        }
        expect(subject.label(_report), findsOneWidget);
        expect(subject.decisions, isEmpty);
      },
    );

    _reviewTest(
      'offers a decision neither on the card nor before the server has given '
      'the wording',
      (tester, subject) async {
        void expectNoDecision() {
          for (final decision in _Decision.values) {
            for (final action in [decision.action, decision.confirm]) {
              expect(findMessage(action, _en), findsNothing);
            }
          }
        }

        await subject.openActivity();
        expectNoDecision();

        final gate = subject.server.readGate = Completer<void>();
        await subject.enterReview();
        expect(
          subject.app.peer.callsTo('statementReviewDetail'),
          isNotEmpty,
        );
        expectNoDecision();

        gate.complete();
        await subject.untilReview();
        subject.expectReview(text: _cardWords);
        expect(subject.decisions, isEmpty);
      },
    );
  });

  group('The related Request', () {
    _reviewTest('is named and opens, and that decides nothing', (
      tester,
      subject,
    ) async {
      subject.server
        ..requestId = _request.id
        ..requestTitle = _request.title;
      await subject.openReview();
      expect(subject.label(_related), findsOneWidget);
      await subject.press(subject.words(_request.title));

      expect(subject.app.address, '$kPathBeaconView/${_request.id}');
      expect(subject.decisions, isEmpty);
    });

    for (final (missing, id, title) in [
      ('its ID', null, _request.title),
      ('its title', _request.id, null),
      ('both', null, null),
    ]) {
      _reviewTest('is left out as a whole when the server hides $missing', (
        tester,
        subject,
      ) async {
        subject.server
          ..requestId = id
          ..requestTitle = title;
        await subject.openReview();
        subject.expectReview();
        expect(subject.label(_related), findsNothing);
        subject.expectNowhere([_request.title, _request.id]);
      });
    }
  });

  _reviewTest(
    'who may see the statement, also via connected apps, is said before any '
    'decision',
    (tester, subject) async {
      await subject.openReview();
      expect(
        subject.on(find.text(_audience, findRichText: true)),
        findsOneWidget,
      );
      expect(subject.decisions, isEmpty);
    },
  );

  group('A decision without a note', () {
    for (final decision in _Decision.values) {
      for (final (having, note) in [
        ('no note', null),
        ('a note of only spaces and line breaks', _blankNote),
      ]) {
        _reviewTest(
          '(${decision.name}, with $having) is sent by one press, and only '
          'its card leaves Activity',
          (tester, subject) async {
            await subject.openReview();
            if (note != null) await subject.writeNote(note);
            expect(subject.decisions, isEmpty);

            await subject.press(subject.label(decision.action));
            subject
              ..expectSent([('R-a', decision, null)])
              ..expectActivity(card: false)
              ..expectNowhere([_words, _cardWords]);
          },
        );
      }
    }
  });

  group('The note', () {
    _reviewTest(
      'is written on demand, and its editor says that only the author '
      'receives it',
      (tester, subject) async {
        await subject.openReview();
        expect(subject.field, findsNothing);

        await subject.openEditor();
        expect(subject.draft, isEmpty);
        expect(
          subject.surfaceTexts.where(_onlyMaria.hasMatch),
          isNotEmpty,
          reason: '${subject.surfaceTexts}',
        );
      },
    );

    _reviewTest(
      'is kept by Done, on the review and for the next edit, and is not sent',
      (tester, subject) async {
        await subject.openReview();
        await subject.writeNote(_note);
        subject.expectReview(note: _note);

        await subject.openEditor(note: _note);
        expect(subject.draft, _note);
        await subject.type(_otherNote);
        await subject.press(subject.label(_done));
        subject.expectReview(note: _otherNote);
        expect(subject.words(_note), findsNothing);
        expect(subject.decisions, isEmpty);
      },
    );

    _reviewTest(
      'is as it was before the edit after Cancel, and is not sent',
      (tester, subject) async {
        await subject.openReview();
        await subject.openEditor();
        await subject.type(_otherNote);
        await subject.press(subject.label(_cancel));
        subject
          ..expectReview()
          ..expectNowhere([_otherNote]);

        await subject.openEditor();
        expect(subject.draft, isEmpty);
        await subject.type(_note);
        await subject.press(subject.label(_done));
        await subject.openEditor(note: _note);
        await subject.type(_otherNote);
        await subject.press(subject.label(_cancel));
        subject
          ..expectReview(note: _note)
          ..expectNowhere([_otherNote]);

        await subject.openEditor(note: _note);
        expect(subject.draft, _note);
        expect(subject.decisions, isEmpty);
      },
    );
  });

  group('A decision with a note', () {
    for (final decision in _Decision.values) {
      _reviewTest(
        '(${decision.name}) is sent with it only once it is confirmed',
        (tester, subject) async {
          await subject.openReview();
          await subject.writeNote(_note);
          await subject.openConfirmation(decision);

          expect(subject.decisions, isEmpty);
          expect(subject.words(_words), findsOneWidget);
          expect(subject.words(_note), findsOneWidget);
          expect(
            subject.surfaceTexts.where(_onlyMaria.hasMatch),
            isNotEmpty,
            reason: '${subject.surfaceTexts}',
          );
          expect(subject.label(decision.other.confirm), findsNothing);

          await subject.press(subject.label(decision.confirm));
          subject
            ..expectSent([('R-a', decision, _note)])
            ..expectActivity(card: false)
            ..expectNowhere([_words, _note]);
        },
      );

      for (final (way, goBack) in <(String, Future<void> Function(_Subject))>[
        ('Back', (subject) => subject.press(subject.label(_back))),
        ('the system Back', (subject) => subject.app.goBack()),
      ]) {
        _reviewTest(
          '(${decision.name}) returns by $way to the review with the note, '
          'where the other decision can be made',
          (tester, subject) async {
            await subject.openReview();
            await subject.writeNote(_note);
            await subject.openConfirmation(decision);
            await goBack(subject);

            subject.expectReview(note: _note);
            expect(subject.decisions, isEmpty);

            await subject.openConfirmation(decision.other);
            expect(subject.words(_note), findsOneWidget);
            expect(subject.label(decision.confirm), findsNothing);
            await subject.press(subject.label(decision.other.confirm));
            subject
              ..expectSent([('R-a', decision.other, _note)])
              ..expectActivity(card: false);
          },
        );
      }
    }
  });

  group('While a decision is on its way', () {
    for (final decision in _Decision.values) {
      for (final note in [null, _note]) {
        _reviewTest(
          '(${decision.name}, ${note == null ? 'without' : 'with'} a note) '
          'neither a second press nor the other decision sends anything',
          (tester, subject) async {
            await subject.openReview();
            if (note != null) {
              await subject.writeNote(note);
              await subject.openConfirmation(decision);
            }
            final gate = subject.server.decideGate = Completer<void>();
            final action = subject.label(
              note == null ? decision.action : decision.confirm,
            );
            expect(action, findsOneWidget);
            final at = tester.getCenter(action);
            await tester.tapAt(at);
            await tester.tapAt(at);
            await subject.app.settle(rounds: 2);
            expect(subject.decisions, hasLength(1));
            // The action may show by now that it is busy.
            await tester.tapAt(at);
            await subject.app.settle(rounds: 2);

            // The other decision may be gone or disabled by now. If it is
            // still there, using it must send nothing.
            Future<void> tryTo(RegExp action) async {
              final target = subject.label(action).hitTestable();
              if (target.evaluate().isEmpty) return;
              await tester.tap(target);
              await subject.app.settle(rounds: 4);
            }

            if (note != null) await subject.app.goBack();
            await tryTo(decision.other.action);
            await tryTo(decision.other.confirm);
            subject.expectSent([('R-a', decision, note)]);

            gate.complete();
            await subject.app.settle();
            subject
              ..expectSent([('R-a', decision, note)])
              ..expectActivity(card: false);
          },
        );
      }
    }
  });

  group('When the author has changed the statement meanwhile, a decision', () {
    for (final (having, note, decision) in [
      ('without a note', null, _Decision.approved),
      ('with a note', _note, _Decision.declined),
    ]) {
      _reviewTest(
        '$having shows the current wording and waits for a new decision '
        'about it',
        (tester, subject) async {
          await subject.openReview();
          if (note != null) {
            await subject.writeNote(note);
            await subject.openConfirmation(decision);
          }
          subject.server.revise();
          await subject.press(
            subject.label(note == null ? decision.action : decision.confirm),
          );

          expect(
            find.text(_hasChanged, findRichText: true).hitTestable(),
            findsOneWidget,
          );
          void expectCurrent() {
            expect(subject.words(_changedWords), findsOneWidget);
            if (note != null) expect(subject.words(note), findsOneWidget);
            for (final line in _words.split('\n')) {
              expect(subject.words(line), findsNothing);
            }
          }

          expectCurrent();
          await subject.app.settle(rounds: 80);
          subject.expectSent([('R-a', decision, note)]);

          // The hint of the author's change may come after the answer. The
          // current wording is still there to be reviewed.
          await subject.invalidate();
          expectCurrent();

          // From the review, or from a confirmation that stayed open.
          if (subject.label(decision.confirm).evaluate().isEmpty) {
            await subject.press(subject.label(decision.action));
          }
          if (note != null) {
            await subject.press(subject.label(decision.confirm));
          }
          subject.expectSent([
            ('R-a', decision, note),
            ('R-b', decision, note),
          ]);
          await subject.invalidate();
          subject.expectActivity(card: false);
        },
      );

      _reviewTest('$having closes the review if the statement is gone', (
        tester,
        subject,
      ) async {
        await subject.openReview();
        if (note != null) {
          await subject.writeNote(note);
          await subject.openConfirmation(decision);
        }
        subject.server.withdrawn = true;
        await subject.press(
          subject.label(note == null ? decision.action : decision.confirm),
        );
        await subject.app.settle(rounds: 80);
        subject
          ..expectActivity(card: false)
          ..expectNowhere([_words, 'Maria', ?note])
          ..expectSent([('R-a', decision, note)]);
      });
    }
  });

  group('When access is lost', () {
    for (final (having, note, decision) in [
      ('without a note', null, _Decision.declined),
      ('with a note', _note, _Decision.approved),
    ]) {
      _reviewTest(
        'a decision $having closes everything with a message that tells '
        'neither who nor why',
        (tester, subject) async {
          subject.server.visible = false;
          await subject.app.openAt(kPathInbox);
          final without = subject.visibleTexts;
          subject.server.visible = true;
          await subject.invalidate();
          subject.server.text = _words;
          await subject.enterReview();
          await subject.untilReview();
          if (note != null) {
            await subject.writeNote(note);
            await subject.openConfirmation(decision);
          }
          subject.server.visible = false;
          await subject.press(
            subject.label(note == null ? decision.action : decision.confirm),
          );

          final messages = textsBeyond(subject.visibleTexts, without)
            ..removeWhere((text) => copyOf(text).isEmpty);
          // An error may come with an action, like that to copy it.
          expect(messages, isNotEmpty);
          for (final message in messages) {
            // Without data the catalog has it only if nothing was filled in.
            expect(message, isNot(contains('Maria')));
            expect(StatementCopy(_en).knows(message), isTrue);
            expect(message, isNot(_hasChanged));
            expect(
              message,
              isNot(
                matches(
                  RegExp(
                    'block|withdr|delet|remov|trust',
                    caseSensitive: false,
                  ),
                ),
              ),
            );
          }
          subject
            ..expectActivity(card: false)
            ..expectNowhere(['Maria', _words, _cardWords, ?note]);

          await subject.app.settle(rounds: 80);
          subject.expectSent([('R-a', decision, note)]);
        },
      );
    }

    for (final (surface, open) in <(String, Future<void> Function(_Subject))>[
      ('the review', (_) async {}),
      (
        'the note editor',
        (subject) async {
          await subject.openEditor(note: _note);
          await subject.type(_otherNote);
        },
      ),
      (
        'the confirmation',
        (subject) => subject.openConfirmation(_Decision.approved),
      ),
    ]) {
      _reviewTest('$surface closes by itself, and nothing of it is left', (
        tester,
        subject,
      ) async {
        await subject.openReview();
        await subject.writeNote(_note);
        await open(subject);
        expect(subject.surfaceTexts, isNotEmpty);

        subject.server.visible = false;
        await subject.invalidate();
        subject
          ..expectActivity(card: false)
          ..expectNowhere(['Maria', _words, _cardWords, _note, _otherNote]);
        expect(subject.decisions, isEmpty);
      });
    }

    _reviewTest(
      'the question whether to discard the note closes with the review',
      (tester, subject) async {
        await subject.openReview();
        await subject.writeNote(_note);
        await subject.app.goBack();
        expect(subject.prompt, findsOneWidget);

        subject.server.visible = false;
        await subject.invalidate();
        subject
          ..expectActivity(card: false)
          ..expectNowhere(['Maria', _words, _note]);
      },
    );

    _reviewTest(
      'because another account signs in, the unsent note goes as well',
      (tester, subject) async {
        await subject.openReview();
        await subject.writeNote(_note);
        await subject.app.switchTo(accountB);
        subject.expectNowhere(['Maria', _words, _note]);
        expect(subject.surfaceTexts, isEmpty);
        expect(subject.decisions, isEmpty);
      },
    );
  });

  group('A decision that is lost on the way', () {
    for (final decision in _Decision.values) {
      for (final note in [null, _note]) {
        _reviewTest(
          '(${decision.name}, ${note == null ? 'without' : 'with'} a note) '
          'says so, keeps everything, and is sent again only on request',
          (tester, subject) async {
            await subject.openReview();
            if (note != null) {
              await subject.writeNote(note);
              await subject.openConfirmation(decision);
            }
            final action = subject.label(
              note == null ? decision.action : decision.confirm,
            );
            final decide = subject.app.peer.answers['statementDecide']!;
            subject.app.peer.answers['statementDecide'] = connectionLost;
            expect(subject.visibleTexts.where(_failure.hasMatch), isEmpty);
            await subject.press(action);

            final errors = subject.visibleTexts.where(_failure.hasMatch);
            expect(errors, isNotEmpty, reason: '${subject.visibleTexts}');
            for (final error in errors) {
              expect(StatementCopy(_en).knows(error), isTrue, reason: error);
            }

            await subject.app.settle(rounds: 120);
            await subject.invalidate();
            expect(subject.words(_words), findsOneWidget);
            if (note != null) expect(subject.words(note), findsOneWidget);
            expect(subject.reviewAction, findsOneWidget);
            subject.expectSent([('R-a', decision, note)]);

            subject.app.peer.answers['statementDecide'] = decide;
            await subject.press(action);
            subject
              ..expectSent([
                ('R-a', decision, note),
                ('R-a', decision, note),
              ])
              ..expectActivity(card: false);
          },
        );
      }
    }
  });

  group('A statement decided on another device', () {
    _reviewTest('closes when a decision about it is refused', (
      tester,
      subject,
    ) async {
      await subject.openReview();
      subject.server.decision = 'declined';
      subject.app.peer.answers['statementDecide'] = (_) =>
          throw const PeerRejection(1003);
      await subject.press(subject.label(_Decision.approved.action));
      subject
        ..expectSent([('R-a', _Decision.approved, null)])
        ..expectActivity(card: false);
    });

    _reviewTest('is not opened for a decision by its link', (
      tester,
      subject,
    ) async {
      subject.server.decision = 'approved';
      await subject.app.openAt('$kPathInbox?statementReview=R-a');
      subject
        ..expectActivity(card: false)
        ..expectNowhere([_cardWords]);
      expect(
        find
            .text(
              lookupL10n(_en).profileStatementUnavailable,
              findRichText: true,
            )
            .hitTestable(),
        findsOneWidget,
      );
    });
  });

  group('Closing the review', () {
    for (final (way, close) in <(String, Future<void> Function(_Subject))>[
      ('its close control', (subject) => subject.press(subject.closeControl)),
      ('Escape', (subject) => subject.key(LogicalKeyboardKey.escape)),
      ('the system Back', (subject) => subject.app.goBack()),
    ]) {
      _reviewTest(
        'by $way decides nothing and returns the focus to its card',
        (tester, subject) async {
          await subject.openReview();
          await close(subject);
          subject.expectActivity(card: true);
          expect(labelHasPrimaryFocus(subject.reviewAction), isTrue);
          expect(subject.decisions, isEmpty);
          await subject.invalidate();
          subject.expectActivity(card: true);
        },
      );

      _reviewTest(
        'by $way with an unsent note asks first, then keeps or discards it',
        (tester, subject) async {
          await subject.openReview();
          await subject.writeNote(_note);

          Future<void> answer({required bool discard}) async {
            await close(subject);
            expect(subject.prompt, findsOneWidget);
            final dialog = tester.widget<TenturaConfirmDialog>(subject.prompt);
            await subject.press(
              find.descendant(
                of: subject.prompt,
                matching: find.text(
                  discard
                      ? dialog.confirmLabel ?? 'OK'
                      : dialog.cancelLabel ?? 'Cancel',
                ),
              ),
            );
            expect(subject.prompt, findsNothing);
          }

          await answer(discard: false);
          subject.expectReview(note: _note);
          await answer(discard: true);
          subject.expectActivity(card: true);
          expect(labelHasPrimaryFocus(subject.reviewAction), isTrue);
          expect(subject.decisions, isEmpty);

          // It was kept nowhere.
          await subject.enterReview();
          await subject.untilReview();
          subject
            ..expectReview()
            ..expectNowhere([_note]);
          await subject.openEditor();
          expect(subject.draft, isEmpty);
        },
      );
    }
  });

  _reviewTest(
    'reporting the statement is confirmed and leaves it to be decided',
    (tester, subject) async {
      await subject.openReview();
      await subject.press(subject.label(_report));
      expect(
        [
          for (final call in subject.app.peer.callsTo('statementReport'))
            call.args,
        ],
        [
          {'revisionId': 'R-a'},
        ],
      );
      expect(
        find.text(_reported, findRichText: true).hitTestable(),
        findsOneWidget,
      );
      subject.expectReview();
      expect(subject.reviewAction, findsOneWidget);
      expect(subject.decisions, isEmpty);
    },
  );

  /// From the open review, with Tab, Enter and typing only.
  Future<void> decideByKeyboard(
    _Subject subject, {
    String text = _words,
  }) async {
    /// Tab reaches [target], which is then on the screen, and Enter uses it.
    Future<void> use(Finder Function() target) async {
      await subject.tabTo(target);
      await subject.app.settle(rounds: 4);
      expect(target().hitTestable(), findsOneWidget, reason: '${target()}');
      await subject.key(LogicalKeyboardKey.enter);
    }

    await use(() => subject.label(_addNoteCopy));
    expect(subject.field, findsOneWidget);
    await subject.tabTo(() => subject.field);
    await subject.type(_note);
    await use(() => subject.label(_done));

    subject.expectReview(text: text, note: _note);
    expect(
      [
        subject.words(_note),
        subject.label(_edit),
        subject.label(_addNoteCopy),
      ].any(subject.isFocused),
      isTrue,
      reason: 'Focused: ${FocusManager.instance.primaryFocus}',
    );

    await use(() => subject.label(_Decision.approved.action));
    expect(subject.decisions, isEmpty);
    await use(() => subject.label(_Decision.approved.confirm));
    subject.expectSent([('R-a', _Decision.approved, _note)]);
    expect(subject.surfaceTexts, isEmpty);
  }

  _reviewTest(
    'with the keyboard alone a note is written and sent with a decision, and '
    'Done returns the focus to the note',
    (tester, subject) async {
      await subject.openReview();
      await decideByKeyboard(subject);
      subject.expectActivity(card: false);
    },
  );

  for (final (what, answer) in <(String, void Function(_Subject))>[
    ('a changed statement', (subject) => subject.server.revise()),
    ('lost access', (subject) => subject.server.visible = false),
    (
      'a lost connection',
      (subject) => subject.app.peer.answers['statementDecide'] = connectionLost,
    ),
  ]) {
    _reviewTest('$what is explained in Russian to a Russian reader', (
      tester,
      subject,
    ) async {
      await subject.openReview();
      final before = subject.visibleTexts;
      final activity = textsOnScreen(tester);
      answer(subject);
      await subject.press(subject.label(_Decision.approved.action));

      final added = textsBeyond(subject.visibleTexts, [...before, ...activity])
        ..removeWhere(
          (text) => copyOf(text, [_words, _changedWords, 'Maria']).length <= 2,
        );
      expect(added, isNotEmpty);
      for (final text in added) {
        expect(text, matches(RegExp('[а-яё]', caseSensitive: false)));
      }
    }, locale: _ru);
  }

  for (final locale in [_en, _ru]) {
    for (final scale in [1.0, 2.0]) {
      group('On a 375x667 phone, in ${locale.languageCode} with text at '
          '${(scale * 100).round()}%,', () {
        const longName = 'Maria Konstantinopolskaya';
        const longTitle =
            'Move the community library catalogue to a new server before the '
            'winter opening hours begin';
        String long(String what) => List.generate(
          30,
          (line) => '$what $line: every table was checked with me.',
        ).join('\n');
        final longWords = long('Line');
        final longNote = long('Remark');
        final data = [longWords, longNote, longTitle, longName];

        void phoneTest(
          String description,
          Future<void> Function(WidgetTester tester, _Subject subject) body,
        ) => _reviewTest(description, locale: locale, (tester, subject) async {
          subject.app.peer.people[_maria.id] = _maria.copyWith(
            displayName: longName,
          );
          subject.server
            ..text = longWords
            ..requestId = _request.id
            ..requestTitle = longTitle;
          await subject.openActivity();
          // From here on, so that only the review is judged.
          await subject.enterReview();
          await subject.untilReview();
          tester.view.physicalSize = smallPhone;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(
            tester.platformDispatcher.clearTextScaleFactorTestValue,
          );
          await subject.app.settle();
          expect(tester.takeException(), isNull);
          await body(tester, subject);
          expect(tester.takeException(), isNull);
        });

        void expectCatalogCopy(_Subject subject) {
          final copy = StatementCopy(locale);
          expect(subject.surfaceTexts, isNotEmpty);
          for (final text in subject.surfaceTexts) {
            expect(
              copy.knows(text, data),
              isTrue,
              reason: 'Not in the ${locale.languageCode} catalog: $text',
            );
          }
        }

        /// [target] is uncut, and both its ends can be scrolled into view.
        Future<void> expectWhole(WidgetTester tester, Finder target) async {
          expect(target, findsOneWidget);
          final element = tester.element(target);
          if (element.renderObject case final RenderParagraph paragraph) {
            expect(paragraph.didExceedMaxLines, isFalse, reason: '$target');
          }
          final scrollable = Scrollable.maybeOf(element, axis: Axis.vertical);
          var window = Offset.zero & smallPhone;
          if (scrollable != null) {
            final box = scrollable.context.findRenderObject()! as RenderBox;
            window = window.intersect(
              box.localToGlobal(Offset.zero) & box.size,
            );
          }
          for (final alignment in [0.0, 1.0]) {
            await Scrollable.ensureVisible(element, alignment: alignment);
            await tester.pump();
            final rect = tester.getRect(target);
            expect(
              alignment == 0 ? rect.top : rect.bottom,
              inInclusiveRange(window.top - 1, window.bottom + 1),
              reason: '$target',
            );
            expect(rect.left, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(smallPhone.width));
          }
          expect(tester.takeException(), isNull);
        }

        /// [target] can be brought above the [keyboard] and is hit there.
        Future<void> expectReachable(
          WidgetTester tester,
          Finder target, {
          double keyboard = 0,
        }) async {
          expect(target, findsOneWidget);
          await Scrollable.ensureVisible(
            tester.element(target),
            alignment: 0.5,
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(target.hitTestable(), findsOneWidget, reason: '$target');
          final centre = tester.getCenter(target).dy;
          const half = kMinInteractiveDimension / 2;
          expect(centre - half, greaterThanOrEqualTo(0), reason: '$target');
          expect(
            centre + half,
            lessThanOrEqualTo(smallPhone.height - keyboard),
            reason: '$target',
          );
        }

        /// The same for an action, which also is 48 px high and has a name.
        Future<void> expectUsable(
          WidgetTester tester,
          Finder target, {
          double keyboard = 0,
        }) async {
          await expectReachable(tester, target, keyboard: keyboard);
          final node = tester.getSemantics(target);
          expect(
            node.rect.height,
            greaterThanOrEqualTo(kMinInteractiveDimension),
            reason: '$target',
          );
          expect(spokenTextOf(node).trim(), isNotEmpty, reason: '$target');
        }

        /// All of [target], with the button around it, ends above the
        /// [keyboard] when it is scrolled into view just as far as needed.
        /// In an area that ran on behind the keyboard it would end there.
        Future<void> expectClearOf(
          WidgetTester tester,
          Finder target,
          double keyboard,
        ) async {
          expect(target, findsOneWidget);
          final button = find.ancestor(
            of: target,
            matching: find.byWidgetPredicate(
              (widget) => widget is ButtonStyleButton || widget is InkWell,
            ),
          );
          final whole = button.evaluate().isEmpty ? target : button.first;
          for (final policy in [
            ScrollPositionAlignmentPolicy.keepVisibleAtStart,
            ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          ]) {
            await Scrollable.ensureVisible(
              tester.element(whole),
              alignmentPolicy: policy,
            );
            await tester.pump();
          }
          expect(
            tester.getRect(whole).bottom,
            lessThanOrEqualTo(smallPhone.height - keyboard + 0.5),
            reason: '$target is behind the keyboard',
          );
        }

        Future<void> press(
          WidgetTester tester,
          _Subject subject,
          RegExp action,
        ) async {
          final target = subject.label(action);
          await expectReachable(tester, target);
          await tester.tap(target);
          await subject.app.settle();
          expect(tester.takeException(), isNull);
        }

        phoneTest('the review can be read to its end and every action used', (
          tester,
          subject,
        ) async {
          expectCatalogCopy(subject);
          for (final text in [
            subject.words(longWords),
            subject.words(longTitle),
            subject.label(_audienceCopy),
          ]) {
            await expectWhole(tester, text);
          }
          for (final action in [
            subject.words(longTitle),
            for (final english in [
              _addNoteCopy,
              _Decision.approved.action,
              _Decision.declined.action,
              _report,
            ])
              subject.label(english),
            subject.closeControl,
          ]) {
            await expectUsable(tester, action);
          }
        });

        phoneTest(
          'the keyboard alone writes a note and sends it with a decision, and '
          'Done returns the focus to the note',
          (tester, subject) => decideByKeyboard(subject, text: longWords),
        );

        phoneTest(
          'the note field and Done stay above the keyboard',
          (tester, subject) async {
            const keyboard = 300.0;
            await press(tester, subject, _addNoteCopy);
            tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
            await subject.app.settle();
            expect(tester.takeException(), isNull);
            for (final text in ['', longNote]) {
              await subject.type(text);
              await subject.app.settle(rounds: 2);
              expect(tester.takeException(), isNull);
              expectCatalogCopy(subject);
              await expectClearOf(tester, subject.field, keyboard);
              await expectReachable(tester, subject.field, keyboard: keyboard);
              await expectClearOf(tester, subject.label(_done), keyboard);
              for (final action in [_done, _cancel]) {
                await expectUsable(
                  tester,
                  subject.label(action),
                  keyboard: keyboard,
                );
              }
            }
          },
        );

        for (final decision in _Decision.values) {
          phoneTest(
            'the confirmation (${decision.name}) can be read to its end and '
            'used',
            (tester, subject) async {
              await press(tester, subject, _addNoteCopy);
              await subject.type(longNote);
              await press(tester, subject, _done);
              expectCatalogCopy(subject);
              await press(tester, subject, decision.action);

              expectCatalogCopy(subject);
              for (final text in [longWords, longNote]) {
                await expectWhole(tester, subject.words(text));
              }
              for (final action in [decision.confirm, _back]) {
                await expectUsable(tester, subject.label(action));
              }
              await press(tester, subject, decision.confirm);
              subject.expectSent([('R-a', decision, longNote)]);
            },
          );
        }
      });
    }
  }
}

/// The signed-in reader and their wire peer for cross-surface journeys.
typedef ReviewReader = _Subject;
