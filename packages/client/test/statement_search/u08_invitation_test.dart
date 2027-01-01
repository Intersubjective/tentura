// An accepted invitation of a new account: the question about the newcomer on
// the Activity card, the setup sheet it opens, writing a statement about them
// without any shared Request, naming them privately, and skipping.
//
// The whole app runs from its address to the server's answer and back to the
// screen; only the transport and the realtime source are faked. No invitation
// is created and no mail is sent: the server starts with the accepted ones.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:http/http.dart' as http;

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';

import '../support/forward_outcome_wire.dart';
import '../support/statement_activity_wire.dart';
import '../support/statement_app_harness.dart';
import '../support/statement_copy.dart';

const _en = Locale('en');
const _ru = Locale('ru');

const _lena = Profile(id: 'Ulena00000001', displayName: 'Lena Smit');
const _luca = Profile(id: 'Uluca00000001', displayName: 'Luca Dias');
const _mia = Profile(id: 'Umia000000001', displayName: 'Mia Chen');
const _sam = Profile(id: 'Usam000000001', displayName: 'Sam Ali');

const _privateName = 'Neighbour Lenochka';
const _words = 'Lena fixed my bike.\nQuickly, and explained how.';

const _answer = 'inviteSeedPromptAnswer';
const _skip = 'inviteSeedPromptSkip';
const _rename = 'contactSet';
const _submit = 'statementSubmit';

final _question = RegExp(r'^What can \{\w+\} help with\?$');
final _joinedTitle = RegExp(r'^\{\w+\} joined Tentura$');
final _accepted = RegExp(r'^Accepted your invitation$');
final _hint = RegExp(
  r'^Write a short example\. \{\w+\} decides whether to publish it\.$',
);
final _writeAbout = RegExp(r'^Write about \{\w+\}$');
final _skipCopy = RegExp(r'^Skip$');
final _changeName = RegExp(r'^Change private name$');
final _confirmName = RegExp(r'^(Save( (private )?name)?|Done|OK)$');
final _save = RegExp(r'^Save$');
final _send = RegExp(r'^Send for approval$');
final _cancel = RegExp(r'^Cancel$');
final _submitted = RegExp(r'^Your statement was submitted\.$');
final _skipFailed = RegExp(r"^Couldn't skip setup\. Try again\.$");
final _unavailable = RegExp(r'^Profile unavailable$');
final _failure = RegExp(
  "(couldn|can|wasn)['’]t|not (sent|saved)|failed|try again",
  caseSensitive: false,
);
final _onlyYou = RegExp(r'^Only you can see this name\.$');
final _retiredCopy = [
  RegExp('Set up access'),
  RegExp('Set what .+ can see'),
  RegExp('Add what .+ can help with'),
];

/// An invitation that was accepted by somebody who was new.
class _Invitee {
  _Invitee(this.person, {required this.age});

  final Profile person;
  final Duration age;

  /// Null when the server leaves them out of its prompt states.
  String? state = 'pending';

  String get receiptId => 'N-invite-${person.id}';
}

/// The server's Activity, prompts and private names of [accountA].
class _Server {
  _Server(this._app) {
    _app.peer
      ..surroundings.addAll(
        activitySurroundings(
          rows: _rows,
          unread: (account) => _rows(account).length,
        ),
      )
      ..surroundings.addAll({
        'invitePromptStates': (String account) => [
          for (final invitee in invitees)
            if (invitee.state case final state?)
              {
                '__typename': 'v2_InviteSeedPromptState',
                'inviterUserId': account,
                'inviteeUserId': invitee.person.id,
                'state': state,
                'slugs': <String>[],
              },
        ],
        'myContacts': (String _) => [
          {
            'subjectId': 'Ucontact00001',
            'contactName': 'A contact',
            'updatedAt': '2026-01-01T12:00:00Z',
          },
          for (final MapEntry(:key, :value) in contacts.entries)
            {
              'subjectId': key,
              'contactName': value,
              'updatedAt': '2026-12-20T12:00:00Z',
            },
        ],
        _answer: true,
        _skip: true,
        _rename: true,
      })
      ..answers.addAll({
        'statementSharedRequests': (_) => const <Object?>[],
        _submit: (call) {
          if (refused.contains(_submit)) connectionLost(call);
          return receiptRow(
            '9',
            subject: invitees
                .singleWhere(
                  (invitee) => invitee.person.id == call.args['subjectId'],
                )
                .person,
          );
        },
      })
      ..intercept = _record;
  }

  final StatementApp _app;
  final invitees = <_Invitee>[];
  final contacts = <String, String>{};

  /// Root fields the server answers with a failure.
  final refused = <String>{};

  /// Every mutation the client sent: root field and arguments.
  final mutations = <({String field, Map<String, Object?> args})>[];

  /// A change the account has not been told about yet.
  final unannounced = <String>{};

  /// Mutations other than noting what was seen, which any item causes.
  List<({String field, Map<String, Object?> args})> get writes => [
    for (final mutation in mutations)
      if (!mutation.field.startsWith('attentionMark')) mutation,
  ];

  List<String> get written => [for (final write in writes) write.field];

  List<Map<String, Object?>> sent(String field) => [
    for (final write in writes)
      if (write.field == field) write.args,
  ];

  http.Response? _record(http.Request request) {
    if (!request.url.path.endsWith('/graphql') || request.body.isEmpty) {
      return null;
    }
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final operation = parseString(body['query'] as String).definitions
        .whereType<OperationDefinitionNode>()
        .singleWhere((op) => op.name?.value == body['operationName']);
    if (operation.type != OperationType.mutation) return null;
    final variables =
        (body['variables'] as Map<String, dynamic>?) ??
        const <String, dynamic>{};
    var failed = false;
    for (final field
        in operation.selectionSet.selections.whereType<FieldNode>()) {
      final name = field.name.value;
      if (name == '__typename') continue;
      final args = <String, Object?>{
        for (final argument in field.arguments)
          argument.name.value: switch (argument.value) {
            VariableNode(:final name) => variables[name.value],
            StringValueNode(:final value) => value,
            _ => null,
          },
      };
      mutations.add((field: name, args: args));
      if (name == _submit) continue;
      if (refused.contains(name)) {
        failed = true;
        continue;
      }
      if (name == _answer || name == _skip) {
        final id = args['subjectId']! as String;
        invitees.singleWhere((invitee) => invitee.person.id == id).state =
            name == _answer ? 'answered' : 'skipped';
        unannounced.add(id);
      }
      if (name == _rename) {
        contacts[args['subjectUserId']! as String] =
            args['contactName']! as String;
      }
    }
    if (!failed) return null;
    return http.Response(
      jsonEncode({
        'data': null,
        'errors': [
          {
            'message': 'error 1',
            'extensions': {'code': '1'},
          },
        ],
      }),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }

  List<ActivityRow> _rows(String account) => [
    if (account == accountA.id)
      for (final invitee in invitees) _receipt(invitee),
  ];

  /// The receipt the server writes when a new account accepts an invitation.
  static ActivityRow _receipt(_Invitee invitee) {
    final id = invitee.person.id;
    return {
      ...attentionStreamRowWire(
        id: invitee.receiptId,
        itemKind: 'receipt',
        beaconId: '',
        kind: 'inviteAccepted',
        title: invitee.person.displayName,
        createdAt: DateTime.now()
            .toUtc()
            .subtract(invitee.age)
            .toIso8601String(),
        actorUserId: id,
        presentationPayloadJson: jsonEncode({'inviteOrigin': 'new_account'}),
      ),
      'category': 'connections',
      'body': 'Created an account via your invitation. You are now connected.',
      'actionUrl': '/#$kPathProfileView/$id',
      'sourceEventKey': 'invitation:I$id:accepted',
      'destinationKind': 'profile',
      'targetEntityId': id,
      'presentationKey': 'invite_accepted',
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
}

/// The receipt of somebody who can no longer be looked up: it carries their
/// name or only says that an invitation was accepted.
final _withdrawnReceipt = _OnPage(
  find.textContaining(
    RegExp('Invitation accepted|Lena Smit'),
    findRichText: true,
  ),
);

/// The part of [parent] that holds the text [part].
class _Containing extends ChainedFinder {
  _Containing(super.parent, this.part);

  final String part;

  @override
  String get description =>
      '${parent.describeMatch(Plurality.many)} naming "$part"';

  @override
  Iterable<Element> filter(Iterable<Element> parentCandidates) =>
      parentCandidates.where(
        (element) => switch (element.widget) {
          final RichText text => text.text.toPlainText().contains(part),
          _ => false,
        },
      );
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

/// The inviter.
class _Inviter {
  _Inviter(this.tester, this.app, {this.locale = _en}) : server = _Server(app);

  final WidgetTester tester;
  final StatementApp app;
  final Locale locale;
  final _Server server;

  Finder copy(RegExp english) => findMessage(english, locale);
  Finder onPage(RegExp english) => _OnPage(copy(english));
  Finder onSurface(RegExp english) => _OnSurface(copy(english));

  /// The question on the Activity card of [name].
  Finder cardQuestion(String name) =>
      _OnPage(_Containing(copy(_question), name));

  Finder writeAbout(String name) =>
      _OnSurface(_Containing(copy(_writeAbout), name));

  Finder get skip => onSurface(_skipCopy);
  Finder get field => _OnSurface(find.byType(EditableText));

  String get draft => tester.widget<EditableText>(field).controller.text;

  void invite(
    Profile person, {
    String? state = 'pending',
    Duration age = const Duration(hours: 1),
  }) {
    app.peer.people[person.id] = person;
    server.invitees.add(_Invitee(person, age: age)..state = state);
  }

  Future<void> open([String path = kPathInbox]) =>
      app.openAt(path, locale: locale);

  /// Lets the app react, also to the hint that follows a settled prompt.
  Future<void> settle() async {
    await app.settle();
    for (final id in [...server.unannounced]) {
      server.unannounced.remove(id);
      await hint(id);
    }
  }

  Future<void> hint(String subjectId) async {
    app.realtime.emitChange(
      RealtimeEntityChange(
        kind: RealtimeEntityKind.inviteSeedPrompt,
        aggregateId: subjectId,
        operation: RealtimeOperation.update,
        source: RealtimeChangeSource.serverInvalidation,
      ),
    );
    await app.settle(rounds: 16);
  }

  Future<void> reloadActivity() async {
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

  Future<void> press(Finder target) async {
    expect(target, findsOneWidget);
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await settle();
  }

  Future<void> openSetup(String name) async {
    await press(cardQuestion(name));
    await app.until(
      'the setup sheet opens',
      () => writeAbout(name).evaluate().isNotEmpty,
    );
  }

  Future<void> openComposer(String name) async {
    await press(writeAbout(name));
    await app.until(
      'the composer opens',
      () => onSurface(_send).evaluate().isNotEmpty,
    );
  }

  Future<void> send(String text) async {
    await tester.enterText(field, text);
    await tester.pump();
    await press(onSurface(_send));
  }

  Future<void> openNameField() async {
    await press(onSurface(_changeName));
    await app.until(
      'the private name can be typed',
      () => field.evaluate().isNotEmpty,
    );
  }

  /// Confirms the typed private name, by its button or else from the keyboard.
  Future<void> confirmName() async {
    if (onSurface(_confirmName).evaluate().isNotEmpty) {
      await press(onSurface(_confirmName));
    } else {
      await tester.showKeyboard(field);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle();
    }
  }

  Future<void> renameTo(String name) async {
    await openNameField();
    await tester.enterText(field, name);
    await tester.pump();
    await confirmName();
  }

  /// Backs out of everything that covers Activity, discarding what is unsent.
  Future<void> leaveAll() async {
    for (var step = 0; step < 4; step++) {
      if (_OnSurface(find.byType(RichText)).evaluate().isEmpty) return;
      await app.goBack();
      final dialog = find.byType(TenturaConfirmDialog);
      if (dialog.evaluate().isNotEmpty) {
        final label = tester.widget<TenturaConfirmDialog>(dialog).confirmLabel!;
        await press(find.descendant(of: dialog, matching: find.text(label)));
      }
    }
    expectNoSurface();
  }

  void expectNoSurface() => expect(
    [
      for (final element in _OnSurface(find.byType(RichText)).evaluate())
        (element.widget as RichText).text.toPlainText(),
    ],
    isEmpty,
    reason: 'Nothing covers Activity',
  );

  void expectActivity() {
    expect(app.address, kPathInbox);
    expectNoSurface();
  }

  void expectReceipt(String name) => expect(
    _OnPage(findWords(name)),
    findsWidgets,
    reason: 'Receipt of $name',
  );

  void expectNoQuestion(String name) =>
      expect(_Containing(copy(_question), name), findsNothing);
}

void _inviterTest(
  String description,
  Future<void> Function(WidgetTester tester, _Inviter inviter) body, {
  Locale locale = _en,
}) => statementTest(
  description,
  (tester, app) => body(tester, _Inviter(tester, app, locale: locale)),
);

void main() {
  for (final action in [_answer, _skip]) {
    _inviterTest(
      'Without retired capabilities, $action settles setup without requesting or sending slugs',
      (tester, inviter) async {
        final documents = <String>[];
        inviter.invite(_lena);
        final peer = inviter.app.peer;
        final previous = peer.intercept;
        peer.intercept = (request) {
          if (request.url.path.endsWith('/graphql') &&
              request.body.isNotEmpty) {
            final payload = jsonDecode(request.body) as Map<String, dynamic>;
            final query = payload['query'] as String;
            if (query.contains('inviteSeedPrompt') ||
                query.contains('invitePromptStates')) {
              documents.add(request.body);
            }
          }
          return previous?.call(request);
        };
        await inviter.open();
        await inviter.openSetup('Lena Smit');
        if (action == _answer) {
          await inviter.openComposer('Lena Smit');
          await inviter.send(_words);
        } else {
          await inviter.press(inviter.skip);
        }
        inviter.expectNoQuestion('Lena Smit');
        expect(
          inviter.server.written,
          action == _answer ? [_submit, _answer] : [_skip],
        );
        expect(inviter.server.sent(action).single['subjectId'], _lena.id);
        expect(documents.join(), contains(action));
        expect(
          documents.join(),
          isNot(matches(RegExp(r'\bslugs?\b', caseSensitive: false))),
        );
      },
    );
  }
  group('The Activity card of an accepted invitation', () {
    _inviterTest('asks what the newcomer can help with', (
      tester,
      inviter,
    ) async {
      inviter.invite(_lena);
      await inviter.open();

      expect(inviter.cardQuestion('Lena Smit'), findsOneWidget);
      expect(
        find.ancestor(
          of: inviter.cardQuestion('Lena Smit'),
          matching: find.byWidgetPredicate((w) => w is FilledButton),
        ),
        findsOneWidget,
        reason: 'A prominent action',
      );
      expect(
        textsOnScreen(tester).where(
          (text) =>
              text.contains('Lena Smit') &&
              RegExp('joined|accepted').hasMatch(text),
        ),
        isNotEmpty,
        reason: 'The card says what happened',
      );
      for (final retired in _retiredCopy) {
        expect(
          find.textContaining(retired),
          findsNothing,
          reason: retired.pattern,
        );
      }
      expect(inviter.server.writes, isEmpty);
    });
  });

  group('The setup sheet', () {
    _inviterTest('offers naming, writing and skipping, and no tags', (
      tester,
      inviter,
    ) async {
      inviter.invite(_lena);
      await inviter.open();
      await inviter.openSetup('Lena Smit');

      for (final part in [
        _joinedTitle,
        _accepted,
        _changeName,
        _question,
        _hint,
        _writeAbout,
        _skipCopy,
      ]) {
        expect(inviter.onSurface(part), findsOneWidget, reason: part.pattern);
      }
      for (final named in [_joinedTitle, _question, _hint]) {
        expect(
          _Containing(inviter.onSurface(named), 'Lena Smit'),
          findsOneWidget,
          reason: named.pattern,
        );
      }
      // The receipt names the person, by their face or in words.
      expect(
        _OnSurface(
          find.byWidgetPredicate(
            (w) =>
                (w is TenturaAvatar && w.profile.id == _lena.id) ||
                (w is RichText && w.text.toPlainText() == 'Lena Smit'),
          ),
        ),
        findsWidgets,
      );
      final shown = textsOnTopRoute().join('\n');
      for (final retired in _retiredCopy) {
        expect(
          retired.hasMatch(shown),
          isFalse,
          reason: retired.pattern,
        );
      }
      expect(find.byWidgetPredicate((w) => w is RawChip), findsNothing);
      expect(inviter.onSurface(_save), findsNothing);
      expect(inviter.server.writes, isEmpty);
    });
  });

  group('Writing about the newcomer', () {
    _inviterTest(
      'needs no shared Request: an empty, unlinked composer sends the words '
      'once, settles the prompt and returns to Activity',
      (tester, inviter) async {
        inviter
          ..invite(_lena)
          ..invite(_luca);
        await inviter.open();
        await inviter.openSetup('Lena Smit');
        await inviter.openComposer('Lena Smit');

        expect(inviter.draft, isEmpty);
        expect(
          _OnSurface(findWords('Write about Lena Smit')),
          findsWidgets,
        );
        expect(inviter.onSurface(RegExp(r'^Remove$')), findsNothing);

        await inviter.send(_words);

        final submit = inviter.app.peer.callsTo(_submit).single;
        expect(submit.args['subjectId'], _lena.id);
        expect(submit.args['text'], _words);
        expect(submit.args['requestId'], isNull);
        expect(inviter.server.written, [_submit, _answer]);
        final answer = inviter.server.sent(_answer).single;
        expect(answer['subjectId'], _lena.id);
        expect(answer['slugs'], isNull);

        inviter.expectActivity();
        expect(inviter.copy(_submitted), findsOneWidget);
        inviter
          ..expectNoQuestion('Lena Smit')
          ..expectReceipt('Lena Smit');
        expect(inviter.cardQuestion('Luca Dias'), findsOneWidget);

        await inviter.reloadActivity();
        inviter
          ..expectNoQuestion('Lena Smit')
          ..expectReceipt('Lena Smit');
        expect(inviter.server.written, [_submit, _answer]);
      },
    );

    for (final (way, leave) in <(String, Future<void> Function(_Inviter))>[
      ('cancelling the composer', (i) => i.press(i.onSurface(_cancel))),
      ('backing out of the composer', (i) => i.app.goBack()),
    ]) {
      _inviterTest('$way settles nothing and keeps the question', (
        tester,
        inviter,
      ) async {
        inviter.invite(_lena);
        await inviter.open();
        await inviter.openSetup('Lena Smit');
        await inviter.openComposer('Lena Smit');

        await leave(inviter);
        expect(inviter.onSurface(_send), findsNothing);
        await inviter.leaveAll();
        await inviter.reloadActivity();

        inviter.expectActivity();
        expect(inviter.cardQuestion('Lena Smit'), findsOneWidget);
        expect(inviter.server.writes, isEmpty);
      });
    }

    _inviterTest('closing the setup sheet settles nothing', (
      tester,
      inviter,
    ) async {
      inviter.invite(_lena);
      await inviter.open();
      await inviter.openSetup('Lena Smit');

      await inviter.app.goBack();
      await inviter.settle();

      inviter.expectActivity();
      expect(inviter.cardQuestion('Lena Smit'), findsOneWidget);
      expect(inviter.server.writes, isEmpty);
    });

    _inviterTest('a failed send keeps the words and the question', (
      tester,
      inviter,
    ) async {
      inviter.invite(_lena);
      await inviter.open();
      await inviter.openSetup('Lena Smit');
      await inviter.openComposer('Lena Smit');
      inviter.server.refused.add(_submit);

      await inviter.send(_words);

      expect(inviter.draft, _words);
      expect(inviter.copy(_submitted), findsNothing);
      expect(inviter.server.written, [_submit]);

      await inviter.leaveAll();
      expect(inviter.cardQuestion('Lena Smit'), findsOneWidget);
      expect(inviter.server.written, [_submit]);
    });

    _inviterTest(
      'is confirmed and sent once even if the prompt cannot be settled',
      (tester, inviter) async {
        inviter.invite(_lena);
        await inviter.open();
        await inviter.openSetup('Lena Smit');
        await inviter.openComposer('Lena Smit');
        inviter.server.refused.add(_answer);

        await inviter.send(_words);

        expect(inviter.onSurface(_send), findsNothing);
        expect(inviter.copy(_submitted), findsOneWidget);
        expect(inviter.server.sent(_answer), isNotEmpty);
        await inviter.leaveAll();
        await inviter.reloadActivity();
        expect(inviter.server.sent(_submit), hasLength(1));
      },
    );
  });

  group('Skip', () {
    _inviterTest(
      'settles only the prompt; the invitation stays and leads to the profile',
      (tester, inviter) async {
        inviter
          ..invite(_lena)
          ..invite(_luca);
        await inviter.open();
        await inviter.openSetup('Lena Smit');

        await inviter.press(inviter.skip);

        expect(inviter.server.written, [_skip]);
        expect(inviter.server.sent(_skip).single, {'subjectId': _lena.id});
        inviter
          ..expectActivity()
          ..expectNoQuestion('Lena Smit')
          ..expectReceipt('Lena Smit');
        expect(inviter.cardQuestion('Luca Dias'), findsOneWidget);
        await inviter.reloadActivity();
        inviter.expectNoQuestion('Lena Smit');

        await inviter.press(_OnPage(findWords('Lena Smit')).first);
        expect(inviter.app.address, '$kPathProfileView/${_lena.id}');
      },
    );

    _inviterTest('that fails keeps the sheet, says so and stays pending', (
      tester,
      inviter,
    ) async {
      inviter.invite(_lena);
      await inviter.open();
      await inviter.openSetup('Lena Smit');
      inviter.server.refused.add(_skip);

      await inviter.press(inviter.skip);

      expect(inviter.onSurface(_skipFailed), findsOneWidget);
      expect(inviter.writeAbout('Lena Smit'), findsOneWidget);
      expect(inviter.server.written, [_skip]);

      await inviter.app.goBack();
      expect(inviter.cardQuestion('Lena Smit'), findsOneWidget);
    });
  });

  group('The private name', () {
    _inviterTest(
      'starts from the public name, is saved once and shown everywhere',
      (tester, inviter) async {
        inviter.invite(_lena);
        await inviter.open();
        await inviter.openSetup('Lena Smit');
        await inviter.openNameField();

        expect(inviter.draft, 'Lena Smit');
        expect(inviter.onSurface(_onlyYou), findsOneWidget);

        await tester.enterText(inviter.field, _privateName);
        await tester.pump();
        await inviter.confirmName();

        expect(inviter.server.written, [_rename]);
        expect(inviter.server.sent(_rename).single, {
          'subjectUserId': _lena.id,
          'contactName': _privateName,
        });
        await inviter.app.until(
          'the setup title shows the saved private name',
          () => _Containing(
            inviter.onSurface(_joinedTitle),
            _privateName,
          ).evaluate().isNotEmpty,
        );
        expect(
          _Containing(inviter.onSurface(_joinedTitle), _privateName),
          findsOneWidget,
        );
        await inviter.app.goBack();
        inviter.expectActivity();
        expect(inviter.cardQuestion(_privateName), findsOneWidget);
      },
    );

    _inviterTest('starts from the private name already given', (
      tester,
      inviter,
    ) async {
      inviter.invite(_lena);
      inviter.server.contacts[_lena.id] = 'Lena next door';
      await inviter.app.valueOf(() async {
        await GetIt.I<ContactsCase>().refresh();
        return null;
      });
      await inviter.open();
      await inviter.openSetup('Lena next door');
      await inviter.openNameField();

      expect(inviter.draft, 'Lena next door');
    });

    _inviterTest('stays after writing and is not part of the statement', (
      tester,
      inviter,
    ) async {
      inviter.invite(_lena);
      await inviter.open();
      await inviter.openSetup('Lena Smit');
      await inviter.renameTo(_privateName);
      await inviter.openComposer(_privateName);
      await inviter.send(_words);

      final submit = inviter.app.peer.callsTo(_submit).single;
      expect(submit.body, isNot(contains(_privateName)));
      expect(inviter.server.written, [_rename, _submit, _answer]);
      inviter
        ..expectActivity()
        ..expectReceipt(_privateName);
    });

    _inviterTest('stays after Skip', (tester, inviter) async {
      inviter.invite(_lena);
      await inviter.open();
      await inviter.openSetup('Lena Smit');
      await inviter.renameTo(_privateName);
      await inviter.press(inviter.skip);

      expect(inviter.server.written, [_rename, _skip]);
      inviter
        ..expectActivity()
        ..expectReceipt(_privateName);
    });

    _inviterTest('that cannot be saved is kept, explained and leaves the '
        'prompt pending', (tester, inviter) async {
      inviter.invite(_lena);
      await inviter.open();
      await inviter.openSetup('Lena Smit');
      await inviter.openNameField();
      await tester.enterText(inviter.field, _privateName);
      await tester.pump();
      inviter.server.refused.add(_rename);
      final before = textsOnScreen(tester);

      await inviter.confirmName();

      expect(
        textsBeyond(textsOnScreen(tester), before).where(_failure.hasMatch),
        isNotEmpty,
      );
      expect(inviter.draft, _privateName);
      expect(inviter.server.written, [_rename]);
      await inviter.leaveAll();
      expect(inviter.cardQuestion('Lena Smit'), findsOneWidget);
      expect(inviter.server.written, [_rename]);
    });

    _inviterTest('is limited to the length the server accepts', (
      tester,
      inviter,
    ) async {
      inviter.invite(_lena);
      await inviter.open();
      await inviter.openSetup('Lena Smit');
      await inviter.renameTo('a' * (kTitleMaxLength + 8));

      expect(
        inviter.server.sent(_rename).single['contactName'],
        'a' * kTitleMaxLength,
      );
    });

    _inviterTest('typed but not confirmed is dropped on the way out', (
      tester,
      inviter,
    ) async {
      inviter.invite(_lena);
      await inviter.open();
      await inviter.openSetup('Lena Smit');
      await inviter.openNameField();
      await tester.enterText(inviter.field, _privateName);
      await tester.pump();

      await inviter.leaveAll();

      expect(inviter.server.writes, isEmpty);
      expect(inviter.cardQuestion('Lena Smit'), findsOneWidget);
    });
  });

  group('A settled or withdrawn prompt', () {
    for (final (having, state) in <(String, String?)>[
      ('was answered', 'answered'),
      ('was skipped', 'skipped'),
      ('is no longer given by the server', null),
    ]) {
      _inviterTest('that $having shows no question at its address', (
        tester,
        inviter,
      ) async {
        inviter
          ..invite(_lena, state: state)
          ..invite(_luca);
        if (state == null) inviter.app.peer.people.remove(_lena.id);
        await inviter.open();

        expect(inviter.cardQuestion('Luca Dias'), findsOneWidget);
        // No other question, under any name.
        expect(inviter.copy(_question), findsOneWidget);
        expect(inviter.copy(_writeAbout), findsNothing);
        if (state == null) {
          expect(_withdrawnReceipt, findsOneWidget);
        } else {
          inviter.expectReceipt('Lena Smit');
        }
      });
    }

    _inviterTest('on another device leaves the open Activity on the hint', (
      tester,
      inviter,
    ) async {
      inviter
        ..invite(_lena)
        ..invite(_luca);
      await inviter.open();
      expect(inviter.cardQuestion('Lena Smit'), findsOneWidget);

      inviter.server.invitees.first.state = 'answered';
      await inviter.hint(_lena.id);

      inviter
        ..expectNoQuestion('Lena Smit')
        ..expectReceipt('Lena Smit');
      expect(inviter.cardQuestion('Luca Dias'), findsOneWidget);
    });

    _inviterTest(
      'of an inaccessible newcomer: the notification leads to an unavailable '
      'profile with nothing to set up or write',
      (tester, inviter) async {
        inviter
          ..invite(_lena, state: null)
          ..invite(_luca);
        inviter.app.peer.people.remove(_lena.id);
        await inviter.open();
        expect(inviter.cardQuestion('Luca Dias'), findsOneWidget);

        await inviter.press(_withdrawnReceipt);

        expect(inviter.app.address, '$kPathProfileView/${_lena.id}');
        expect(inviter.copy(_unavailable), findsOneWidget);
        expect(onTopRoute(inviter.copy(_writeAbout)), findsNothing);
        expect(onTopRoute(inviter.copy(_question)), findsNothing);
        expect(inviter.server.writes, isEmpty);
      },
    );
  });

  group('Several accepted invitations', () {
    for (final (where, path) in [
      ('Activity', kPathInbox),
      ('Notification history', kPathInboxHistory),
    ]) {
      _inviterTest('each have their own receipt and question in $where', (
        tester,
        inviter,
      ) async {
        inviter
          ..invite(_lena)
          ..invite(_luca, age: const Duration(hours: 2))
          ..invite(_mia, age: const Duration(hours: 3))
          ..invite(_sam, age: const Duration(days: 10));
        await inviter.open(path);
        final question = inviter.copy(_question);

        for (final person in [_lena, _luca, _mia, _sam]) {
          expect(
            _Containing(question, person.displayName),
            findsOneWidget,
            reason: person.displayName,
          );
        }
        expect(find.textContaining('Set up access'), findsNothing);
        expect(find.textContaining('Skip all'), findsNothing);
      });
    }

    _inviterTest('are skipped one by one', (tester, inviter) async {
      inviter
        ..invite(_lena)
        ..invite(_luca, age: const Duration(hours: 2))
        ..invite(_mia, age: const Duration(hours: 3));
      await inviter.open();
      await inviter.openSetup('Luca Dias');
      await inviter.press(inviter.skip);

      expect(inviter.server.written, [_skip]);
      expect(inviter.server.sent(_skip).single, {'subjectId': _luca.id});
      inviter
        ..expectNoQuestion('Luca Dias')
        ..expectReceipt('Luca Dias');
      expect(inviter.cardQuestion('Lena Smit'), findsOneWidget);
      expect(inviter.cardQuestion('Mia Chen'), findsOneWidget);
    });

    test('have no batch row or batch sheet left in the client', () {
      final retired = RegExp(
        'PromptBatchSheet|UpdatesCollapsedInvitePromptRow',
      );
      final generated = RegExp(r'/_g/|\.(g|freezed|gr|config)\.dart$');
      final sources = [
        for (final file in Directory('lib').listSync(recursive: true))
          if (file is File &&
              file.path.endsWith('.dart') &&
              !generated.hasMatch(file.path))
            file,
      ];
      expect(sources, isNotEmpty);
      expect([
        for (final file in sources)
          if (retired.hasMatch(file.readAsStringSync())) file.path,
      ], isEmpty);
    });
  });

  for (final locale in [_en, _ru]) {
    group('On a 375 by 667 phone in ${locale.languageCode}', () {
      _inviterTest(
        'the card and the setup sheet fit, with the keyboard open, and Write '
        'and Skip can be tapped',
        locale: locale,
        (tester, inviter) async {
          tester.view.physicalSize = smallPhone;
          inviter.invite(_lena);
          await inviter.open();
          final catalog = StatementCopy(locale);
          const name = 'Lena Smit';

          void expectWhole(Finder finder) {
            final elements = finder.evaluate().toList();
            expect(elements, isNotEmpty);
            for (final element in elements) {
              final paragraph = element.renderObject! as RenderParagraph;
              final text = paragraph.text.toPlainText();
              expect(paragraph.didExceedMaxLines, isFalse, reason: text);
              final left = paragraph.localToGlobal(Offset.zero).dx;
              expect(left, greaterThanOrEqualTo(0), reason: text);
              expect(
                left + paragraph.size.width,
                lessThanOrEqualTo(smallPhone.width),
                reason: text,
              );
            }
          }

          void expectFromCatalog(Iterable<String> texts) {
            expect(texts, isNotEmpty);
            expect(
              texts.where(
                (text) =>
                    // An age such as "1h" is a number with a unit.
                    !text.startsWith(RegExp(r'\d')) &&
                    !catalog.knows(text, [name, _privateName]),
              ),
              isEmpty,
              reason: 'Copy outside the ${locale.languageCode} catalog',
            );
          }

          expectWhole(inviter.cardQuestion(name));
          expect(inviter.cardQuestion(name).hitTestable(), findsOneWidget);
          expectFromCatalog(
            textsOnScreen(
              tester,
            ).where((text) => text.contains(name) && text != name),
          );

          await inviter.openSetup(name);
          expectFromCatalog(textsOnTopRoute().where((text) => text != name));
          expectWhole(_OnSurface(find.byType(RichText)));

          await inviter.openNameField();
          tester.view.viewInsets = const FakeViewPadding(bottom: 300);
          await inviter.app.settle();
          await tester.ensureVisible(inviter.field);
          await inviter.app.settle(rounds: 3);
          expect(inviter.field.hitTestable(), findsOneWidget);
          expect(
            tester.getRect(inviter.field).bottom,
            lessThanOrEqualTo(smallPhone.height - 300),
          );
          expectWhole(inviter.onSurface(_onlyYou));
          await tester.enterText(inviter.field, _privateName);
          await tester.pump();
          await inviter.confirmName();
          expect(inviter.server.written, [_rename]);
          tester.view.resetViewInsets();
          await inviter.app.settle();

          for (final target in [
            inviter.writeAbout(_privateName),
            inviter.skip,
          ]) {
            await tester.ensureVisible(target);
            await inviter.app.settle(rounds: 2);
            expect(target.hitTestable(), findsOneWidget);
            expectWhole(target);
          }

          await inviter.openComposer(_privateName);
          await inviter.app.goBack();
          if (inviter.skip.evaluate().isEmpty) {
            await inviter.openSetup(_privateName);
          }
          await inviter.press(inviter.skip);
          expect(inviter.server.written, [_rename, _skip]);
          inviter.expectActivity();
        },
      );
    });
  }
}
