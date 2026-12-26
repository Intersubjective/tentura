// Writing a statement from a profile: the composer, its Request picker and
// what is sent, from a press on the profile through the production client to
// the server's answer and back to the screen.
//
// Everything is found by the words of the localization catalogs. The composer
// and the picker open over the profile in its own navigator.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/data/service/network_reachability.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/domain/entity/realtime/realtime_connection_status.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';

import '../support/keyboard_focus.dart';
import '../support/statement_app_harness.dart';
import '../support/statement_copy.dart';

const _en = Locale('en');
const _ru = Locale('ru');

/// Server order: neither alphabetical nor by ID.
const _requests = [
  (id: 'Brequest00002', title: 'Move the database'),
  (id: 'Brequest00003', title: 'Zinc roof repair'),
  (id: 'Brequest00001', title: 'Borrow a ladder'),
];
const _draft = '  Alex restored our backups.\nTwice, at night. ';
const _maxLength = 2048;

const _refusedLink = 1001;
const _rateLimited = 1005;

final _named = profileRow(
  '1',
  author: maria,
  text: 'Alex helped me set up PostgreSQL.',
);
final _ownSelf = profileRow(
  '3',
  author: accountA,
  subject: accountA,
  text: 'I can lend a trailer and drive it.',
);

final _related = RegExp(r'^Related Requests$');
final _cancel = RegExp(r'^Cancel$');
final _remove = RegExp(
  r'^Remove( the| this)?( link| request)?$',
  caseSensitive: false,
);
final _noLink = RegExp(r'^Continue without a link$');
final _disclosure = RegExp('connected apps', caseSensitive: false);

enum _Kind {
  named('statementSubmit', r'^Write about \{\w+\}$', r'^Send for approval$'),
  self('statementPublish', r'^Add a statement$', r'^Publish$');

  const _Kind(this.write, this._entry, this._send);

  /// The one operation that this composer sends.
  final String write;
  final String _entry;
  final String _send;

  RegExp get entry => RegExp(_entry);
  RegExp get send => RegExp(_send);
}

/// Text or an icon button's tooltip that reads as a catalog message whose
/// English wording matches [english]. Placeholders match anything.
Finder _copy(RegExp english, Locale locale) {
  Map<String, dynamic> read(String code) =>
      jsonDecode(File('l10n/app_$code.arb').readAsStringSync())
          as Map<String, dynamic>;
  final source = read('en');
  final target = read(locale.languageCode);
  final patterns = [
    for (final MapEntry(:key, :value) in source.entries)
      if (!key.startsWith('@') && value is String && english.hasMatch(value))
        if (target[key] case final String message)
          RegExp(
            '^${RegExp.escape(copyOf(message.replaceAll(RegExp(r'\{\w+\}'), 'PLACEHOLDER'))).replaceAll('PLACEHOLDER', '.+')}\$',
          ),
  ];
  return find.byWidgetPredicate((widget) {
    final text = switch (widget) {
      final RichText rich => rich.text.toPlainText(includePlaceholders: false),
      IconButton(:final tooltip?) => tooltip,
      _ => null,
    };
    return text != null &&
        patterns.any((pattern) => pattern.hasMatch(copyOf(text)));
  }, description: 'copy "${english.pattern}" in ${locale.languageCode}');
}

/// The part of [matching] that is on the topmost route.
Finder _onTop(Finder matching) {
  final wanted = matching.evaluate().toSet();
  return find.byElementPredicate(
    (element) =>
        wanted.contains(element) &&
        (ModalRoute.of(element)?.isCurrent ?? false),
    description: '$matching on the topmost route',
  );
}

/// One person writing on one profile.
class _Writer {
  _Writer(this.tester, this.app, this.kind, {this.locale = _en});

  final WidgetTester tester;
  final StatementApp app;
  final _Kind kind;
  final Locale locale;

  Future<void> openProfile({
    List<Map<String, Object?>> rows = const [],
    List<({String id, String title})> requests = const [],
  }) async {
    final published = [...rows];
    app.peer.answers['statementProfileList'] = (call) => [
      for (final row in published)
        if (row['subjectId'] == call.args['subjectId']) row,
    ];
    app.peer.answers['statementSharedRequests'] = (_) => [
      for (final request in requests)
        {
          '__typename': 'v2_StatementRequest',
          'id': request.id,
          'title': request.title,
        },
    ];
    app.peer.answers['statementSubmit'] = (_) => receiptRow('9');
    app.peer.answers['statementPublish'] = (call) {
      published.add(
        profileRow(
          '9',
          author: accountA,
          subject: accountA,
          text: call.args['text']! as String,
        ),
      );
      return {...receiptRow('9', subject: accountA), 'receipt': 'published'};
    };
    await switch (kind) {
      _Kind.named => app.openProfile(locale: locale),
      _Kind.self => app.openOwnProfile(locale: locale),
    };
  }

  /// The profile action, wherever it is; the composer's title may read alike.
  Finder get entry => _copy(kind.entry, locale);

  Finder label(RegExp english) => _onTop(_copy(english, locale));

  Finder get send => label(kind.send);

  /// The composer's own field: the profile under it has inline fields too.
  Finder get field => _onTop(
    find.descendant(
      of: find.byType(TenturaSheetBody),
      matching: find.byType(EditableText),
    ),
  );

  String get draft => tester.widget<EditableText>(field).controller.text;

  /// Statement mutations only: the peer records no other root field, so a
  /// contact write is not counted here.
  List<StatementCall> get writes => [
    for (final call in app.peer.calls)
      if (!call.field.endsWith('List') &&
          !call.field.endsWith('Detail') &&
          call.field != 'statementSharedRequests')
        call,
  ];

  List<Object?> written(String argument) => [
    for (final call in writes) call.args[argument],
  ];

  /// What the topmost route shows, without icons.
  List<String> get texts => [
    for (final element in _onTop(find.byType(RichText)).evaluate())
      if ((element.widget as RichText).text.toPlainText(
            includePlaceholders: false,
          )
          case final text when RegExp(r'\p{L}', unicode: true).hasMatch(text))
        text,
  ];

  Future<void> press(Finder target) async {
    expect(target, findsOneWidget);
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await app.settle();
  }

  Future<void> openComposer() async {
    await press(entry);
    await app.until('the composer opens', () => field.evaluate().isNotEmpty);
    expect(field, findsOneWidget);
    expect(ownsPrimaryFocus(field), isTrue, reason: 'Ready for typing');
  }

  Future<void> type(String text) async {
    await tester.enterText(field, text);
    await tester.pump();
  }

  /// With a link chosen, its row or its title leads to the picker.
  Future<void> openPicker({String? chosen}) async {
    final row = label(_related);
    expect(row, findsOneWidget);
    await press(row);
    if (chosen != null && label(_noLink).evaluate().isEmpty) {
      await press(_onTop(findWords(chosen)));
    }
    expect(label(_noLink), findsOneWidget, reason: 'The picker is open');
  }

  Future<void> choose(String title, {String? instead}) async {
    await openPicker(chosen: instead);
    await press(_onTop(findWords(title)));
    expect(label(_noLink), findsNothing, reason: 'Back in the composer');
    expect(_onTop(findWords(title)), findsOneWidget);
  }

  /// Presses send and returns the texts that were not on screen before.
  Future<List<String>> sendAndRead() async {
    final before = textsOnScreen(tester);
    await press(send);
    return textsBeyond(textsOnScreen(tester), before);
  }

  void expectClosed() {
    expect(_copy(kind.send, locale), findsNothing);
    // No sheet on any route: the composer, with its field, is gone.
    // `openComposer` proves the field lives in one.
    expect(find.byType(TenturaSheetBody), findsNothing);
  }

  void expectSendEnabled({required bool enabled, required String reason}) {
    final flags = tester.getSemantics(send).getSemanticsData().flagsCollection;
    expect(
      flags.isEnabled,
      enabled ? Tristate.isTrue : Tristate.isFalse,
      reason: reason,
    );
  }

  Future<void> focusAndOpen() async {
    expect(entry, findsOneWidget);
    await tester.ensureVisible(entry);
    Focus.of(tester.element(entry)).requestFocus();
    await tester.pump();
    expect(labelHasPrimaryFocus(entry), isTrue);
    await key(LogicalKeyboardKey.enter);
    expect(field, findsOneWidget, reason: 'Enter opens the composer');
  }

  Future<void> key(LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await app.settle();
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

/// Declares [body] once per composer.
void _forBoth(
  String description,
  Future<void> Function(WidgetTester tester, _Writer writer) body,
) {
  for (final kind in _Kind.values) {
    statementTest(
      '$description (${kind == _Kind.named ? 'about another' : 'about me'})',
      (tester, app) => body(tester, _Writer(tester, app, kind)),
    );
  }
}

/// The app leaves the screen and returns, and the connection is back.
Future<void> _comeBackOnline(WidgetTester tester, StatementApp app) async {
  final reachability = GetIt.I<NetworkReachability>()..reportTransportFailure();
  [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ].forEach(tester.binding.handleAppLifecycleStateChanged);
  reachability.reportSuccess();
  app.realtime.emitStatus(
    RealtimeConnectionStatus(
      connectionEpoch: 2,
      phase: RealtimeConnectionPhase.authenticated,
      accountId: accountA.id,
    ),
  );
  for (final reason in [
    RealtimeCatchUpReason.appResumed,
    RealtimeCatchUpReason.webVisibilityRestored,
    RealtimeCatchUpReason.webSocketReconnected,
  ]) {
    app.realtime.emitCatchUp(accountId: accountA.id, reason: reason);
  }
  await app.settle(rounds: 80);
}

/// Every mutation the client sends from now on, as its request body.
List<String> _recordMutations(StatementApp app) {
  final bodies = <String>[];
  app.peer.intercept = (request) {
    if (request.body.isEmpty) return null;
    if (jsonDecode(request.body) case {
      'query': final String query,
    } when query.trimLeft().startsWith('mutation')) {
      bodies.add(request.body);
    }
    return null;
  };
  return bodies;
}

void main() {
  group('The composer about another person', () {
    for (final (having, rows, requests) in [
      (
        'nothing written or shared',
        <Map<String, Object?>>[],
        _requests.take(0),
      ),
      ('statements and shared Requests', [_named], _requests),
    ]) {
      statementTest('opens from a profile with $having', (tester, app) async {
        final writer = _Writer(tester, app, _Kind.named);
        await writer.openProfile(rows: rows, requests: [...requests]);
        expect(find.text('Write about Alex Stone'), findsOneWidget);

        await writer.openComposer();
        expect(
          _onTop(find.text('Write about Alex Stone')),
          findsWidgets,
          reason: 'The title',
        );
        for (final part in [
          'Related Requests',
          'Send for approval',
          'Cancel',
        ]) {
          expect(_onTop(findWords(part)), findsOneWidget, reason: part);
        }
        expect(writer.writes, isEmpty);
      });
    }

    statementTest(
      'sends the exact words once, without a link, when nothing is shared',
      (tester, app) async {
        final writer = _Writer(tester, app, _Kind.named);
        await writer.openProfile();
        await writer.openComposer();
        await writer.type(_draft);
        await app.settle();
        expect(writer.writes, isEmpty, reason: 'Typing sends nothing');

        await writer.press(writer.send);

        final call = writer.writes.single;
        expect(call.field, 'statementSubmit');
        expect(call.account, accountA.id);
        expect(call.args, {
          'subjectId': alex.id,
          'text': _draft,
          'submissionKey': isA<String>().having(
            (key) => key.trim(),
            'key',
            isNotEmpty,
          ),
          'requestId': null,
        });
      },
    );
  });

  group('The composer about myself', () {
    for (final (having, rows) in [
      ('no statements', <Map<String, Object?>>[]),
      ('a statement', [_ownSelf]),
    ]) {
      statementTest(
        'publishes from an own profile with $having, which then shows the '
        'new statement',
        (tester, app) async {
          final writer = _Writer(tester, app, _Kind.self);
          await writer.openProfile(rows: rows, requests: _requests);
          expect(find.text('Add a statement'), findsOneWidget);
          await writer.openComposer();
          expect(writer.writes, isEmpty, reason: 'Opening sends nothing');
          for (final part in ['How can you help?', 'Publish', 'Cancel']) {
            expect(_onTop(findWords(part)), findsOneWidget, reason: part);
          }
          expect(_onTop(findWords('Send for approval')), findsNothing);
          void expectNoRequestLink() {
            expect(writer.label(_related), findsNothing);
            expect(writer.label(_noLink), findsNothing);
            for (final request in _requests) {
              expect(_onTop(findWords(request.title)), findsNothing);
            }
          }

          expectNoRequestLink();

          const words = 'I repair bicycles on Sundays. ';
          await writer.type(words);
          await app.settle();
          expect(writer.writes, isEmpty, reason: 'Nothing is sent unasked');
          expectNoRequestLink();
          final reads = app.peer.callsTo('statementProfileList').length;

          await writer.press(writer.send);

          final call = writer.writes.single;
          expect(call.field, 'statementPublish');
          expect(call.args, {
            'text': words,
            'submissionKey': isA<String>().having(
              (key) => key.trim(),
              'key',
              isNotEmpty,
            ),
            'statementId': null,
            'baseRevisionId': null,
            'requestId': null,
          });
          writer.expectClosed();
          await app.until(
            'the statements are read again',
            () => app.peer.callsTo('statementProfileList').length > reads,
          );
          await app.settle();
          expect(findWords(words), findsOneWidget);
          for (final row in rows) {
            expect(findWords(row['text']! as String), findsOneWidget);
          }
        },
      );
    }
  });

  group('Before anything is sent, the audience is explained', () {
    /// All wording of the open composer, once the explanation is in view
    /// together with the send action.
    Future<String> explanation(WidgetTester tester, _Writer writer) async {
      await writer.openProfile();
      await writer.openComposer();
      final audience = _onTop(
        find.textContaining(
          _disclosure,
          findRichText: true,
        ),
      );
      expect(audience, findsOneWidget);
      for (final part in [audience, writer.send]) {
        expect(
          part.hitTestable(),
          findsOneWidget,
          reason: 'Seen together with the action',
        );
      }
      expect(writer.writes, isEmpty);
      return writer.texts.join('\n').toLowerCase();
    }

    void expectPlaces(String text) {
      for (final place in ['profile', 'search', 'forward', 'connected apps']) {
        expect(text, contains(place));
      }
    }

    statementTest(
      'as those who see both people, after the subject approves',
      (tester, app) async {
        final writer = _Writer(tester, app, _Kind.named);
        final text = await explanation(tester, writer);
        expectPlaces(text);
        expect(
          text,
          matches(RegExp('(after|once|when|until|if)[^.]*approve')),
        );
        expect(text, matches(RegExp('both|you and alex')));
        expect(text, contains('name'));
        expect(text, matches(RegExp('words|text|what you wr')));
      },
    );

    statementTest(
      'as those who see me, with nobody’s approval',
      (tester, app) async {
        final writer = _Writer(tester, app, _Kind.self);
        final text = await explanation(tester, writer);
        expectPlaces(text);
        expect(text, matches(RegExp('who (can )?see (you|the author)')));
        expect(text, isNot(contains('approv')));
      },
    );
  });

  group('The Request picker', () {
    statementTest(
      'lists the shared Requests by title in server order and takes no '
      'address',
      (tester, app) async {
        final semantics = tester.ensureSemantics();
        final writer = _Writer(tester, app, _Kind.named);
        await writer.openProfile(requests: _requests);
        await writer.openComposer();
        await writer.type(_draft);
        await writer.openPicker();

        final asked = app.peer.callsTo('statementSharedRequests');
        expect(asked, isNotEmpty);
        for (final call in asked) {
          expect(call.args, {'subjectId': alex.id});
        }
        final tops = [
          for (final request in _requests)
            tester.getTopLeft(_onTop(findWords(request.title))).dy,
        ];
        expect(tops, [...tops]..sort());
        expect(tops.toSet(), hasLength(_requests.length));
        expect(
          _onTop(find.byType(EditableText)),
          findsNothing,
          reason: 'No URL or ID can be typed',
        );
        final copy = StatementCopy(_en);
        for (final text in writer.texts) {
          expect(
            copy.knows(text, [
              for (final request in _requests) request.title,
              alex.displayName,
            ]),
            isTrue,
            reason: 'Neither a shared Request nor interface copy: $text',
          );
        }
        expect(writer.writes, isEmpty);
        semantics.dispose();
      },
    );

    statementTest(
      'returns with one title, a way to remove it and who will see it',
      (tester, app) async {
        final writer = _Writer(tester, app, _Kind.named);
        await writer.openProfile(requests: _requests);
        await writer.openComposer();
        await writer.type(_draft);
        expect(writer.label(_remove), findsNothing);
        final before = writer.texts;
        await writer.choose(_requests[1].title);

        expect(writer.draft, _draft);
        expect(writer.label(_remove), findsOneWidget);
        for (final other in [_requests[0], _requests[2]]) {
          expect(_onTop(findWords(other.title)), findsNothing);
        }
        expect(
          textsBeyond(writer.texts, before).join('\n').toLowerCase(),
          matches(RegExp('only[^.]*access[^.]*link')),
        );
      },
    );

    statementTest(
      'replaces the chosen Request, and only the last one is sent',
      (tester, app) async {
        final writer = _Writer(tester, app, _Kind.named);
        await writer.openProfile(requests: _requests);
        await writer.openComposer();
        await writer.type(_draft);
        await writer.choose(_requests[0].title);
        await writer.choose(_requests[2].title, instead: _requests[0].title);

        expect(_onTop(findWords(_requests[0].title)), findsNothing);
        expect(writer.draft, _draft);
        expect(writer.writes, isEmpty);
        await writer.press(writer.send);
        expect(writer.written('requestId'), [_requests[2].id]);
        expect(writer.written('text'), [_draft]);
      },
    );

    statementTest(
      'can be undone: a removed link is not sent and the text stays',
      (tester, app) async {
        final writer = _Writer(tester, app, _Kind.named);
        await writer.openProfile(requests: _requests);
        await writer.openComposer();
        await writer.type(_draft);
        await writer.choose(_requests[0].title);
        await writer.press(writer.label(_remove));

        expect(_onTop(findWords(_requests[0].title)), findsNothing);
        expect(writer.label(_remove), findsNothing);
        expect(writer.draft, _draft);
        await writer.press(writer.send);
        expect(writer.written('requestId'), [null]);
        expect(writer.written('text'), [_draft]);
      },
    );

    statementTest(
      'can be left without choosing any of the shared Requests',
      (tester, app) async {
        final writer = _Writer(tester, app, _Kind.named);
        await writer.openProfile(requests: _requests);
        await writer.openComposer();
        await writer.type(_draft);
        await writer.openPicker();
        await writer.press(writer.label(_noLink));

        expect(writer.label(_noLink), findsNothing);
        expect(writer.draft, _draft);
        expect(writer.label(_remove), findsNothing);
        await writer.press(writer.send);
        expect(writer.written('requestId'), [null]);
        expect(writer.written('text'), [_draft]);
      },
    );

    statementTest(
      'without shared Requests says so and leads back to a text that can be '
      'sent',
      (tester, app) async {
        final writer = _Writer(tester, app, _Kind.named);
        await writer.openProfile();
        await writer.openComposer();
        await writer.type(_draft);
        await writer.openPicker();

        final text = writer.texts.join('\n').toLowerCase();
        expect(text, matches(RegExp('no [^.]*requests')));
        expect(text, matches(RegExp('still (write|send|submit)')));

        await writer.press(writer.label(_noLink));
        expect(writer.label(_noLink), findsNothing);
        expect(writer.draft, _draft);
        await writer.press(writer.send);
        expect(writer.written('requestId'), [null]);
        expect(writer.written('text'), [_draft]);
      },
    );
  });

  statementTest(
    'shared Requests that could not be read can be read again or left out',
    (tester, app) async {
      final writer = _Writer(tester, app, _Kind.named);
      await writer.openProfile(requests: _requests);
      final answer = app.peer.answers['statementSharedRequests']!;
      app.peer.answers['statementSharedRequests'] = connectionLost;
      await writer.openComposer();
      await writer.type(_draft);
      await writer.openPicker();
      expect(writer.texts.join().toLowerCase(), isNot(contains('no shared')));

      app.peer.answers['statementSharedRequests'] = answer;
      await writer.press(writer.label(RegExp(r'^Try again$')));
      await writer.press(_onTop(findWords(_requests[0].title)));
      expect(writer.draft, _draft);
      await writer.press(writer.send);
      expect(writer.written('requestId'), [_requests[0].id]);
    },
  );

  statementTest(
    'the composer and its picker close unsent when another account signs in',
    (tester, app) async {
      final writer = _Writer(tester, app, _Kind.named);
      await writer.openProfile(requests: _requests);
      await writer.openComposer();
      await writer.type(_draft);
      await writer.openPicker();

      await app.switchTo(accountB);
      writer.expectClosed();
      expect(_copy(_noLink, _en), findsNothing);
      expect(findWords('Alex restored our backups'), findsNothing);
      expect(writer.writes, isEmpty);
    },
  );

  statementTest(
    'a refused link is cleared and explained, and only another press sends '
    'the text without it',
    (tester, app) async {
      final writer = _Writer(tester, app, _Kind.named);
      await writer.openProfile(requests: _requests);
      await writer.openComposer();
      await writer.type(_draft);
      await writer.choose(_requests[0].title);
      app.peer.answers['statementSubmit'] = (_) =>
          throw const PeerRejection(_refusedLink);

      final message = await writer.sendAndRead();
      expect(
        message.join('\n').toLowerCase(),
        matches(
          RegExp(
            '(link|request)[^.]*'
            "(no longer available|unavailable|not available|isn['’]t available)",
          ),
        ),
      );
      expect(findWords(message.first).hitTestable(), findsWidgets);
      expect(writer.draft, _draft);
      expect(_onTop(findWords(_requests[0].title)), findsNothing);
      expect(writer.label(_remove), findsNothing);

      app.peer.answers['statementSubmit'] = (_) => receiptRow('9');
      await _comeBackOnline(tester, app);
      expect(writer.written('requestId'), [_requests[0].id]);

      await writer.press(writer.send);
      expect(writer.written('requestId'), [_requests[0].id, null]);
      expect(writer.written('text'), [_draft, _draft]);
      expect(writer.written('submissionKey').toSet(), hasLength(2));
      writer.expectClosed();
    },
  );

  group('A send that fails', () {
    for (final (failure, answer) in <(String, Object? Function(StatementCall))>[
      ('on a lost connection', connectionLost),
      ('on a rate limit', (_) => throw const PeerRejection(_rateLimited)),
    ]) {
      /// Writes the draft, with a link where there can be one, and fails.
      Future<void> failToSend(_Writer writer) async {
        await writer.openProfile(requests: _requests);
        final accepted = writer.app.peer.answers[writer.kind.write]!;
        await writer.openComposer();
        await writer.type(_draft);
        if (writer.kind == _Kind.named) await writer.choose(_requests[0].title);
        writer.app.peer.answers[writer.kind.write] = answer;

        final error = await writer.sendAndRead();
        expect(error, isNotEmpty, reason: 'The failure is shown');
        expect(
          find.text(error.first, findRichText: true).hitTestable(),
          findsWidgets,
          reason: 'and nothing covers it',
        );
        expect(writer.writes, hasLength(1));
        writer.app.peer.answers[writer.kind.write] = accepted;
      }

      void expectKept(_Writer writer) {
        expect(writer.draft, _draft);
        if (writer.kind == _Kind.named) {
          expect(_onTop(findWords(_requests[0].title)), findsOneWidget);
        }
      }

      _forBoth(
        '$failure keeps everything and is repeated unchanged only when '
        'pressed',
        (tester, writer) async {
          await failToSend(writer);
          expectKept(writer);

          await _comeBackOnline(tester, writer.app);
          expect(writer.writes, hasLength(1), reason: 'Nothing resends it');
          expectKept(writer);

          await writer.press(writer.send);
          expect(writer.writes, hasLength(2));
          expect(writer.writes.last.args, writer.writes.first.args);
          expect(writer.writes.last.field, writer.kind.write);
          writer.expectClosed();
        },
      );

      _forBoth('$failure and is then reworded is a new submission', (
        tester,
        writer,
      ) async {
        await failToSend(writer);
        const reworded = '$_draft And once more.';
        await writer.type(reworded);
        await writer.press(writer.send);

        expect(writer.written('text'), [_draft, reworded]);
        expect(writer.written('submissionKey').toSet(), hasLength(2));
        expect(
          writer.writes.last.args['requestId'],
          writer.writes.first.args['requestId'],
        );
      });

      for (final (change, relink, sent) in [
        (
          'given another link',
          (_Writer writer) => writer.choose(
            _requests[1].title,
            instead: _requests[0].title,
          ),
          _requests[1].id,
        ),
        (
          'unlinked',
          (_Writer writer) => writer.press(writer.label(_remove)),
          null,
        ),
      ]) {
        statementTest('$failure and is then $change is a new submission', (
          tester,
          app,
        ) async {
          final writer = _Writer(tester, app, _Kind.named);
          await failToSend(writer);
          await relink(writer);
          await writer.press(writer.send);

          expect(writer.written('requestId'), [_requests[0].id, sent]);
          expect(writer.written('text'), [_draft, _draft]);
          expect(writer.written('submissionKey').toSet(), hasLength(2));
        });
      }
    }
  });

  group('The send action', () {
    _forBoth('needs words, and at most 2048 characters', (
      tester,
      writer,
    ) async {
      final semantics = tester.ensureSemantics();
      await writer.openProfile();
      await writer.openComposer();
      for (final (reason, text) in [
        ('empty', ''),
        ('blank', ' \n\t '),
        ('too long', 'a' * (_maxLength + 1)),
      ]) {
        await writer.type(text);
        await writer.app.settle();
        writer.expectSendEnabled(enabled: false, reason: reason);
        await tester.ensureVisible(writer.send);
        await tester.tap(writer.send, warnIfMissed: false);
        await writer.app.settle();
        expect(writer.writes, isEmpty, reason: reason);
      }

      final longest = 'a' * _maxLength;
      await writer.type(longest);
      await writer.app.settle();
      writer.expectSendEnabled(enabled: true, reason: 'exactly the limit');
      await writer.press(writer.send);
      expect(writer.written('text'), [longest]);
      semantics.dispose();
    });

    _forBoth('sends once however often it is pressed while sending', (
      tester,
      writer,
    ) async {
      await writer.openProfile();
      final accepted = writer.app.peer.answers[writer.kind.write]!;
      final gate = Completer<void>();
      writer.app.peer.answers[writer.kind.write] = (call) async {
        await gate.future;
        return accepted(call);
      };
      await writer.openComposer();
      await writer.type(_draft);
      await tester.ensureVisible(writer.send);
      await tester.pump();
      final position = tester.getCenter(writer.send);
      // Before the next frame, and again while the answer is held.
      await tester.tapAt(position);
      await tester.tapAt(position);
      await writer.app.settle();
      expect(writer.writes, hasLength(1));
      await tester.tapAt(position);
      await writer.app.settle();
      expect(writer.writes, hasLength(1));

      gate.complete();
      await writer.app.settle(rounds: 20);
      expect(writer.writes, hasLength(1));
      writer.expectClosed();
    });
  });

  statementTest(
    'the confirmation is only that the statement was submitted, and the same '
    'when the subject went out of sight meanwhile',
    (tester, app) async {
      final writer = _Writer(tester, app, _Kind.named);
      await writer.openProfile(rows: [_named]);
      await writer.openComposer();
      await writer.type(_draft);
      final visible = await writer.sendAndRead();
      writer.expectClosed();
      expect(visible, isNotEmpty);
      final words = visible.join('\n').toLowerCase();
      expect(words, contains('submitted'));
      expect(
        words,
        isNot(
          matches(
            RegExp(
              'deliver|seen|approv|publish|visib|block',
            ),
          ),
        ),
      );

      await writer.openProfile(rows: [_named]);
      await writer.openComposer();
      await writer.type(_draft);
      app.peer.people.remove(alex.id);
      app.peer.answers['statementProfileList'] = (_) => const <Object?>[];
      app.realtime.emitChange(
        const RealtimeEntityChange(
          kind: RealtimeEntityKind.relationship,
          aggregateId: 'Urelation0001',
          operation: RealtimeOperation.update,
          source: RealtimeChangeSource.serverInvalidation,
        ),
      );
      await app.until(
        'the profile behind the composer is gone',
        () => findWords(_named['text']! as String).evaluate().isEmpty,
      );
      await app.settle();
      expect(findWords('You trust them'), findsNothing);
      expect(writer.field, findsOneWidget);
      expect(writer.draft, _draft);

      final hidden = await writer.sendAndRead();
      expect(writer.written('subjectId'), [alex.id, alex.id]);
      expect(writer.written('text'), [_draft, _draft]);
      expect(hidden, visible);
      writer.expectClosed();
    },
  );

  statementTest(
    'a private contact name is neither written nor sent by the composer, and '
    'renaming writes no statement',
    (tester, app) async {
      const private = 'Sanya from chess';
      const renamed = 'Sasha the climber';
      void serveContact(String name) => app.peer.surroundings['myContacts'] = [
        {
          'subjectId': alex.id,
          'contactName': name,
          'updatedAt': '2026-01-01T12:00:00Z',
        },
      ];
      final writer = _Writer(tester, app, _Kind.named);
      app.peer.surroundings['contactSet'] = true;
      await writer.openProfile(requests: _requests);
      serveContact(private);
      await app.valueOf(() async {
        await GetIt.I<ContactsCase>().refresh();
        return null;
      });
      await app.settle();
      // The viewer's own name for Alex is the one shown to them everywhere.
      expect(find.text('Write about $private'), findsOneWidget);

      final mutations = _recordMutations(app);
      await writer.openComposer();
      await writer.type(_draft);
      await writer.choose(_requests[0].title);
      await writer.press(writer.send);
      expect(writer.writes, hasLength(1));
      expect(
        [
          for (final body in mutations)
            (jsonDecode(body) as Map)['operationName'],
        ],
        ['StatementSubmit'],
        reason: 'Nothing else is written',
      );
      expect(mutations.single, isNot(contains(private)));
      expect(GetIt.I<ContactsCase>().nameOf(alex.id), private);

      mutations.clear();
      serveContact(renamed);
      await writer.press(find.widgetWithIcon(IconButton, Icons.more_vert));
      await writer.press(writer.label(RegExp(r'^Rename$')));
      // The rename prompt is a dialog, not the composer's sheet.
      await tester.enterText(_onTop(find.byType(EditableText)), renamed);
      await tester.pump();
      await writer.press(writer.label(RegExp(r'^Save$')));
      expect(mutations, hasLength(1));
      expect(mutations.single, contains(renamed));
      expect(mutations.single, contains('contactSet'));
      expect(writer.writes, hasLength(1), reason: 'No new statement');
      expect(find.text('Write about $renamed'), findsOneWidget);
    },
  );

  group('Leaving the composer', () {
    final ways = <String, Future<void> Function(WidgetTester, _Writer)>{
      'Cancel': (_, writer) => writer.press(writer.label(_cancel)),
      'Escape': (_, writer) => writer.key(LogicalKeyboardKey.escape),
      'Back': (tester, writer) async {
        await tester.binding.handlePopRoute();
        await writer.app.settle();
      },
    };
    final prompt = find.byType(TenturaConfirmDialog);

    for (final MapEntry(key: way, value: leave) in ways.entries) {
      _forBoth(
        'by $way without changes asks nothing and returns the focus',
        (tester, writer) async {
          await writer.openProfile();
          await writer.focusAndOpen();
          await leave(tester, writer);

          expect(prompt, findsNothing);
          writer.expectClosed();
          expect(writer.entry, findsOneWidget);
          expect(labelHasPrimaryFocus(writer.entry), isTrue);
          expect(writer.writes, isEmpty);
        },
      );

      _forBoth(
        'by $way with unsent text asks first, then keeps or discards it',
        (tester, writer) async {
          await writer.openProfile();
          await writer.focusAndOpen();
          await writer.type(_draft);

          Future<void> answer({required bool discard}) async {
            await leave(tester, writer);
            expect(prompt, findsOneWidget);
            final dialog = tester.widget<TenturaConfirmDialog>(prompt);
            await writer.press(
              find.descendant(
                of: prompt,
                matching: find.text(
                  discard
                      ? dialog.confirmLabel ?? 'OK'
                      : dialog.cancelLabel ?? 'Cancel',
                ),
              ),
            );
            expect(prompt, findsNothing);
          }

          await answer(discard: false);
          expect(writer.draft, _draft);
          await answer(discard: true);
          writer.expectClosed();
          expect(writer.entry, findsOneWidget);
          expect(labelHasPrimaryFocus(writer.entry), isTrue);
          expect(writer.writes, isEmpty);
        },
      );
    }
  });

  group('With a keyboard alone', () {
    _forBoth('the text has the focus first and Tab reaches every action', (
      tester,
      writer,
    ) async {
      await writer.openProfile();
      await writer.focusAndOpen();
      expect(ownsPrimaryFocus(writer.field), isTrue);
      await writer.type(_draft);
      for (final target in [
        if (writer.kind == _Kind.named) _related,
        _cancel,
        writer.kind.send,
      ]) {
        await writer.tabTo(() => writer.label(target));
      }
      expect(writer.writes, isEmpty);
    });

    statementTest(
      'a linked statement is written and sent, and the focus returns to the '
      'profile',
      (tester, app) async {
        final writer = _Writer(tester, app, _Kind.named);
        await writer.openProfile(requests: _requests);
        await writer.focusAndOpen();
        await writer.type(_draft);
        await writer.tabTo(() => writer.label(_related));
        await writer.key(LogicalKeyboardKey.enter);
        expect(writer.label(_noLink), findsOneWidget);
        await writer.tabTo(() => _onTop(findWords(_requests[1].title)));
        await writer.key(LogicalKeyboardKey.enter);
        expect(writer.draft, _draft);
        await writer.tabTo(() => writer.send);
        await writer.key(LogicalKeyboardKey.enter);

        expect(writer.written('requestId'), [_requests[1].id]);
        expect(writer.written('text'), [_draft]);
        writer.expectClosed();
        expect(labelHasPrimaryFocus(writer.entry), isTrue);
      },
    );
  });

  for (final locale in [_en, _ru]) {
    final language = locale.languageCode;

    statementTest(
      'the text field, link removal and actions are named for a screen '
      'reader, in $language',
      (tester, app) async {
        final semantics = tester.ensureSemantics();
        final copy = StatementCopy(locale);
        for (final kind in _Kind.values) {
          final writer = _Writer(tester, app, kind, locale: locale);
          await writer.openProfile(requests: _requests);
          await writer.openComposer();
          await writer.type(_draft);
          if (kind == _Kind.named) await writer.choose(_requests[0].title);

          final field = tester.getSemantics(writer.field).getSemanticsData();
          final names = [
            for (final line in '${field.label}\n${field.hint}'.split('\n'))
              if (copyOf(line).length > 2 &&
                  line.contains(RegExp(r'\p{L}', unicode: true)))
                line,
          ];
          expect(names, isNotEmpty, reason: 'The field has a name');
          for (final name in names) {
            expect(
              copy.knows(name, [alex.displayName]),
              isTrue,
              reason: 'Not in the $language catalog: $name',
            );
          }
          for (final english in [
            if (kind == _Kind.named) ...[_related, _remove],
            _cancel,
            kind.send,
          ]) {
            final target = writer.label(english);
            expect(target, findsOneWidget);
            final data = tester.getSemantics(target).getSemanticsData();
            expect('${data.label}${data.tooltip}'.trim(), isNotEmpty);
            if (english != _related) {
              expect(
                data.hasAction(SemanticsAction.tap),
                isTrue,
                reason: '$english',
              );
            }
          }
        }
        semantics.dispose();
      },
    );

    group('On a 375x667 phone with the keyboard up, in $language,', () {
      const keyboard = 300.0;
      const longTitle =
          'Move the community library catalogue to a new server before the '
          'winter opening hours begin';
      const long = (id: 'Brequest00004', title: longTitle);
      final longDraft = List.generate(
        30,
        (line) => 'Line $line: Alex checked every table with me.',
      ).join('\n');

      /// Scrolls [target] up if need be. Its 48 px must end above the
      /// keyboard, and it must be what a tap there hits.
      Future<void> expectReachable(WidgetTester tester, Finder target) async {
        expect(target, findsOneWidget);
        await Scrollable.ensureVisible(
          tester.element(target),
          alignment: 0.5,
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        final centre = tester.getCenter(target).dy;
        const half = kMinInteractiveDimension / 2;
        expect(centre - half, greaterThanOrEqualTo(0), reason: '$target');
        expect(
          centre + half,
          lessThanOrEqualTo(smallPhone.height - keyboard),
          reason: '$target',
        );
        expect(target.hitTestable(), findsOneWidget, reason: '$target');
        expect(
          tester.getSemantics(target).rect.height,
          greaterThanOrEqualTo(kMinInteractiveDimension),
          reason: '$target',
        );
      }

      void expectCatalogCopy(_Writer writer) {
        final copy = StatementCopy(locale);
        for (final text in writer.texts) {
          expect(
            copy.knows(text, [longTitle, alex.displayName]),
            isTrue,
            reason: 'Not in the $language catalog: $text',
          );
        }
      }

      Future<void> raiseKeyboard(WidgetTester tester, StatementApp app) async {
        tester.view
          ..physicalSize = smallPhone
          ..viewInsets = const FakeViewPadding(bottom: keyboard);
        await app.settle();
        expect(tester.takeException(), isNull);
      }

      for (final kind in _Kind.values) {
        statementTest(
          'the composer about ${kind == _Kind.named ? 'another' : 'me'} fits',
          (tester, app) async {
            final semantics = tester.ensureSemantics();
            final writer = _Writer(tester, app, kind, locale: locale);
            await writer.openProfile(requests: [long]);
            await writer.openComposer();
            await writer.type(longDraft);
            if (kind == _Kind.named) await writer.choose(longTitle);
            await raiseKeyboard(tester, app);

            expect(writer.label(_disclosure), findsOneWidget);
            expectCatalogCopy(writer);
            for (final control in [
              if (kind == _Kind.named) _remove,
              _cancel,
              kind.send,
            ]) {
              await expectReachable(tester, writer.label(control));
            }

            // What an answer adds to the screen is localized as well.
            void expectLocalized(List<String> added) {
              expect(added, isNotEmpty);
              for (final text in added) {
                expect(
                  StatementCopy(
                    locale,
                  ).knows(text, [longDraft, longTitle, alex.displayName]),
                  isTrue,
                  reason: 'Not in the $language catalog: $text',
                );
              }
            }

            if (kind == _Kind.named) {
              final accepted = app.peer.answers[kind.write]!;
              app.peer.answers[kind.write] = (_) =>
                  throw const PeerRejection(_refusedLink);
              expectLocalized(await writer.sendAndRead());
              expect(tester.takeException(), isNull);
              app.peer.answers[kind.write] = accepted;
            }
            expectLocalized(await writer.sendAndRead());
            writer.expectClosed();
            expect(writer.written('text').toSet(), {longDraft});
            expect(tester.takeException(), isNull);
            semantics.dispose();
          },
        );
      }

      for (final (having, requests) in [
        ('a long title', [long]),
        ('nothing to choose', <({String id, String title})>[]),
      ]) {
        statementTest('the picker with $having fits', (tester, app) async {
          final semantics = tester.ensureSemantics();
          final writer = _Writer(tester, app, _Kind.named, locale: locale);
          await writer.openProfile(requests: requests);
          await writer.openComposer();
          await writer.type(longDraft);
          await raiseKeyboard(tester, app);
          await writer.openPicker();
          expect(tester.takeException(), isNull);

          expectCatalogCopy(writer);
          for (final request in requests) {
            await expectReachable(
              tester,
              _onTop(findWords(request.title)),
            );
          }
          await expectReachable(tester, writer.label(_noLink));
          await writer.press(writer.label(_noLink));
          expect(writer.draft, longDraft);
          expect(tester.takeException(), isNull);
          semantics.dispose();
        });
      }
    });
  }
}
