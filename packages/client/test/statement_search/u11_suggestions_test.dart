import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/forward/domain/forward_target_profile.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_row.dart';
import 'package:tentura/features/forward/ui/widget/forward_send_form.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../features/beacon_create/copy_existing_action_test_support.dart';
import '../features/forward/support/forward_screen_wire_harness.dart';
import '../features/forward/support/forward_transparency_harness.dart';
import '../support/bond_only_user_wire.dart';
import '../support/field_search_wire.dart';
import '../support/remote_wire_harness.dart';
import '../support/typography_expectations.dart';
import '../support/users_fetch_by_ids_wire.dart';

const _dina = 'Udina00000001';
const _boris = 'Uboris0000001';
const _alex = 'Ualex00000001';
const _lena = 'Ulena00000001';
const _bond = 'Ubond00000001';
const _author = Profile(id: 'Uquote0000001', displayName: 'Nina Reed');
const _quote = 'Alex repairs vintage touring bikes after work.';
const _note = 'Can we meet on Tuesday?';
const _word = 'велосипед';
const _title = 'Bring a ladder';
const _phone = Size(375, 667);
const _en = Locale('en');
const _tall = Size(1000, 1700);
const _help = ForwardRecipientPicker.canHelpSectionKey;
const _name = ForwardRecipientPicker.byNameSectionKey;
const _direct = ForwardRecipientPicker.directSectionKey;
final _search = find.byType(TenturaSearchField);
final _sheet = find.byWidgetPredicate((w) => w is BottomSheet || w is Dialog);
Finder _avatar(String id) =>
    find.byKey(TestIds.key(TestIds.forwardRecipientDetails(id)));
Finder _text(String text) => find.textContaining(text, findRichText: true);

List<Map<String, dynamic>> _people() => [
  wireForwardPerson(_boris, 'Boris', score: 90),
  wireForwardPerson(_alex, 'Alex Green', score: 75),
  wireForwardPerson(_lena, 'Lena', score: 50),
  wireForwardPerson(_dina, 'Dina', score: 10),
];

String _query(WireSent r) => (r.variables['query'] as String? ?? '').trim();

/// Dispatch on the GraphQL field rather than prescribing a client operation name.
class _Wire extends ForwardScreenWire {
  _Wire() : super(people: _people()) {
    onOperation = observe;
  }

  final requests = <WireSent>[];
  final mutations = <String>[];
  final labelReads = <String>[];
  final waits = <String, Completer<void>>{};
  final quotes = <String, Map<String, Object?>>{};
  List<String> Function(String) rank = (_) => [_dina, _boris];
  String availability = 'ready';
  String defaultQuery = _title;
  bool post = false;
  bool failed = false;
  bool timedOut = false;
  String? preselect;

  void observe(WireSent r, String document) {
    if (RegExp(r'\bmutation\b').hasMatch(document) &&
        RegExp(r'\bbeacon(Create|Update)\w*\b').hasMatch(document)) {
      mutations.add(r.operationName);
    }
    if (document.contains('personTopCapabilities')) {
      labelReads.add(r.operationName);
    }
    if (!RegExp(r'\bforwardSuggestions\b').hasMatch(document)) return;
    requests.add(r);
    if (failed) {
      errors[r.operationName] = {'message': 'Suggestions unavailable'};
    } else {
      errors.remove(r.operationName);
    }
  }

  @override
  Future<Map<String, dynamic>> respond(WireSent request) async {
    if (requests.contains(request)) {
      final query = _query(request);
      final answer = {
        '__typename': 'query_root',
        'forwardSuggestions': {
          '__typename': 'v2_ForwardSuggestions',
          'availability': availability,
          'query': query.isEmpty ? defaultQuery : query,
          'people': [
            for (final id in rank(query))
              searchPerson(
                Profile(
                  id: id,
                  displayName:
                      people.firstWhere((p) => p['id'] == id)['displayName']
                          as String,
                ),
                reason: quotes.containsKey(id) ? 'semantic' : 'keyword',
                quote: quotes[id],
              ),
          ],
        },
      };
      await waits[query]?.future;
      if (timedOut) throw TimeoutException('No suggestion response');
      return answer;
    }
    switch (request.operationName) {
      case 'BeaconFetchById':
        final data = await super.respond(request);
        if (post) (data['beacon_by_pk'] as Map)['kind'] = BeaconKind.post.value;
        return data;
      case 'PostBudInviteCandidates':
        return {
          '__typename': 'query_root',
          'postBudInviteCandidates': [
            for (final id in [_dina, _alex, _boris])
              {
                '__typename': 'PostBudInviteCandidate',
                'userId': id,
                'warm': true,
                'outcome': id == _alex ? 'alreadyInvited' : 'invited',
                'pretick': false,
                'viaUserId': null,
                'hasWritten': id == _dina,
              },
          ],
        };
      case 'PersonTopCapabilitiesBatch':
        return {
          '__typename': 'query_root',
          'personTopCapabilitiesBatch': <Object>[],
        };
      case 'UsersFetchByIds':
        return {
          '__typename': 'query_root',
          'user': [
            for (final id in (request.variables['ids'] as List).cast<String>())
              {
                ...wireUserRow(id),
                'display_name': id == _author.id
                    ? _author.displayName
                    : people.firstWhere((p) => p['id'] == id)['displayName'],
              },
          ],
        };
      case 'ForwardCandidateContextFetch':
        return {
          '__typename': 'query_root',
          'forwardCandidateContext': {
            '__typename': 'ForwardCandidateContext',
            'status': 'longPath',
            'candidate_joined_at': '2020-03-04T00:00:00.000Z',
            'nodes': <Object>[],
          },
        };
      case 'BeaconLineageForwardSuggestions':
        final data = await super.respond(request);
        final lineage = data['beaconLineageForwardSuggestions'] as Map;
        for (final row in (lineage['suggestions'] as List).cast<Map>()) {
          row['autoSelect'] = row['userId'] == preselect;
        }
        return data;
      default:
        return super.respond(request);
    }
  }

  void refresh([
    RealtimeEntityKind kind = RealtimeEntityKind.relationship,
  ]) => realtime.emitChange(
    RealtimeEntityChange(
      kind: kind,
      aggregateId: forwardViewer.id,
      actorUserId: forwardViewer.id,
      operation: RealtimeOperation.update,
      source: RealtimeChangeSource.serverInvalidation,
    ),
  );

  Future<void> open(
    WidgetTester t,
    Future<void> Function() body, {
    Size size = _tall,
    Locale locale = _en,
  }) => run(
    t,
    () async {
      await _pause(t);
      expect(find.byType(ScreenLoadErrorPanel), findsNothing);
      await body();
    },
    size: size,
    locale: locale,
    preselectLineage: preselect != null,
    withCandidateDetails: true,
  );
}

Future<void> _pause(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(seconds: 1));
  await t.pumpAndSettle();
}

Future<void> _type(WidgetTester t, String text) async {
  await t.enterText(_search, text);
  await _pause(t);
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

/// Unlike forwardListed (a scrolling helper that collects a set), keep
/// duplicates. The tall surface mounts the entire list, including its headers.
void _sections(WidgetTester t, List<Object> expected) {
  final keys = {
    _help,
    _name,
    _direct,
    ForwardRecipientPicker.newSectionKey,
    ForwardRecipientPicker.throughSectionKey,
    ForwardRecipientPicker.widerSectionKey,
  };
  final actual = <Object>[];
  for (final element
      in find
          .byWidgetPredicate(
            (w) => w is ForwardRecipientRow || keys.contains(w.key),
          )
          .evaluate()) {
    final w = element.widget;
    actual.add(w is ForwardRecipientRow ? w.candidate.id : w.key!);
  }
  expect(actual, expected);
  expect(t.takeException(), isNull);
}

Future<void> _writeNote(WidgetTester t, String id) async {
  await _tap(t, find.byKey(TestIds.key(TestIds.forwardSubmit)));
  await _tap(t, find.byKey(ForwardSendForm.noteButtonKey(id)));
  await t.enterText(
    find.descendant(
      of: find.byKey(ForwardSendForm.recipientKey(id)),
      matching: find.byType(TextField),
    ),
    _note,
  );
  await t.pumpAndSettle();
  await _tap(t, find.byType(TenturaDismissButton));
}

Future<Map<String, dynamic>> _send(
  WidgetTester t,
  _Wire wire,
  String id, {
  bool note = false,
}) async {
  await _tap(t, find.byKey(TestIds.key(TestIds.forwardSubmit)));
  expect(find.byKey(ForwardSendForm.recipientKey(id)), findsOneWidget);
  if (note) expect(find.text(_note), findsOneWidget);
  await _tap(t, find.byKey(TestIds.key(TestIds.forwardSendFormSubmit)));
  final vars = wire.sentNamed('ForwardBeacon').single.variables;
  expect(vars['recipientIds'], [id]);
  if (note)
    expect(jsonDecode(vars['perRecipientNotes'] as String), {id: _note});
  return vars;
}

_Wire _withAlex() => _Wire()
  ..rank = ((_) => [_alex, _dina])
  ..quotes[_alex] = searchQuote(_author, _quote);

List<Map<String, dynamic>> _postPeople() => [
  wireForwardPerson(_dina, 'Dina', score: 15),
  wireForwardPerson(
    _alex,
    'Alex Green',
    score: 100,
    pausedUntil: DateTime.utc(2099),
  ),
  wireForwardPerson(_boris, 'Boris', score: 70),
];

class _Editor extends CopyEditorWire {
  _Editor({this.post = false});
  final bool post;
  final wire = _Wire();
  String title = '';
  String description = '';

  @override
  Future<Map<String, dynamic>> respond(WireSent call) async {
    if (wire.requests.contains(call)) return wire.respond(call);
    switch (call.operationName) {
      case 'ForwardCandidatesFetch':
        return {'forwardCandidates': post ? _postPeople() : wire.people};
      case 'BeaconCreate':
      case 'BeaconUpdateDraft':
        title = call.variables['title'] as String? ?? title;
        description = call.variables['description'] as String? ?? description;
        wire.defaultQuery = '$title $description'.trim();
        wire.rank = (_) => [title == 'Bring a bicycle' ? _boris : _dina];
        return {
          call.operationName == 'BeaconCreate'
              ? 'beaconCreate'
              : 'beaconUpdateDraft': {
            '__typename': 'v2_Beacon',
            'id': post ? savedPostId : savedRequestId,
          },
        };
      case 'BeaconSetMedia':
        return {
          'beaconSetMedia': {
            '__typename': 'v2_Beacon',
            'id': call.variables['id'],
            'primaryNeedSlug': null,
            'coverImageId': null,
            'coverThumbImageId': null,
            'coverSource': 0,
          },
        };
      default:
        return super.respond(call);
    }
  }
}

/// [suggested]: whom the answer names. The list itself is kept between visits
/// to the step, so its rows do not tell that the answer has arrived.
Future<void> _recipients(
  WidgetTester t, {
  bool post = false,
  String? suggested,
}) async {
  await _tap(
    t,
    post
        ? postNextButton
        : find.byKey(TestIds.key(TestIds.requestRecipientsTab)),
  );
  await waitForEditorState(
    t,
    () => forwardRow(_alex).evaluate().isNotEmpty,
    description: 'list the recipients',
  );
  if (suggested != null) {
    final cubit = BlocProvider.of<ForwardCubit>(
      t.element(find.byType(ForwardRecipientPicker)),
    );
    await waitForEditorState(
      t,
      () => cubit.state.suggestions.any((hit) => hit.id == suggested),
      description: 'answer with the suggestions for the draft',
    );
  }
  await settleEditor(t);
}

Future<void> _checkPost(WidgetTester t) async {
  expect(await forwardListed(t), [_boris, _dina, _alex]);
  final cubit = BlocProvider.of<ForwardCubit>(
    t.element(find.byType(ForwardRecipientPicker)),
  );
  // A paused person is visible, but has neither a checkbox nor a tap action.
  expect(forwardCheckbox(_alex), findsNothing);
  expect(t.widget<TenturaListRow>(forwardRow(_alex)).onTap, isNull);
  expect(cubit.state.selectedIds, isEmpty);
  await _tap(t, forwardRow(_dina));
  expect(cubit.state.selectedIds, {_dina});
  await _type(t, 'bor');
  expect(await forwardListed(t), [_boris]);
  await _tap(t, forwardRow(_boris));
  expect(cubit.state.selectedIds, {_dina, _boris});
}

void main() {
  setUpAll(loadBundledBodyFont);

  testWidgets(
    'empty search shows its hint and the Request ranking, not score order',
    (t) async {
      final w = _Wire();
      await w.open(t, () async {
        expect(_search, findsOneWidget);
        expect(
          t.widget<EditableText>(find.byType(EditableText)).controller.text,
          isEmpty,
        );
        expect(find.text('Name or skill'), findsOneWidget);
        expect(w.requests, hasLength(1));
        expect(w.requests.single.variables['beaconId'], forwardRequestId);
        expect(_query(w.requests.single), isEmpty);
        _sections(t, [_help, _dina, _boris, _direct, _alex, _lena]);
      });
    },
  );

  testWidgets(
    'typing pauses replace the query; clear and whitespace restore the unchanged Request',
    (t) async {
      final w = _Wire()..rank = (q) => q.isEmpty ? [_dina] : [_boris];
      await w.open(t, () async {
        expect(_text(_title), findsOneWidget);
        for (final blank in ['', '   ']) {
          for (var n = 1; n <= _word.length; n++) {
            await t.enterText(_search, _word.substring(0, n));
            await t.pump(const Duration(milliseconds: 15));
          }
          await _pause(t);
          expect(_text(_title), findsOneWidget);
          _sections(t, [_help, _boris]);
          await _type(t, blank);
          _sections(t, [_help, _dina, _direct, _boris, _alex, _lena]);
        }
        expect(w.requests.map(_query), ['', _word, '', _word, '']);
        expect(w.cubit.state.selectedIds, isEmpty);
        expect(
          w.requests.map((r) => r.variables['beaconId']),
          everyElement(forwardRequestId),
        );
        expect(w.mutations, isEmpty);
        expect(w.cubit.state.beacon!.title, _title);
        expect(_text(_title), findsOneWidget);
      });
    },
  );

  for (final next in ['new text', '']) {
    testWidgets(
      'a late match is ignored after ${next.isEmpty ? 'clearing' : 'changing'} the search',
      (t) async {
        final gate = Completer<void>();
        final w = _Wire()
          ..waits['old text'] = gate
          ..rank = (q) => [
            q.isEmpty
                ? _dina
                : q == 'old text'
                ? _boris
                : _alex,
          ];
        await w.open(t, () async {
          await _type(t, 'old text');
          await _type(t, next);
          final expected = next.isEmpty
              ? [_help, _dina, _direct, _boris, _alex, _lena]
              : [_help, _alex];
          final before = await forwardListed(t);
          gate.complete();
          await _pause(t);
          expect(w.requests.map(_query), ['', 'old text', next]);
          expect(before, expected.whereType<String>());
          _sections(t, expected);
        });
      },
    );
  }

  testWidgets(
    'names win duplicates and description-only hits follow ranked matches',
    (t) async {
      final w = _Wire()
        ..people = [
          wireForwardPerson(_alex, 'Alex Bike', score: 1),
          wireForwardPerson(_dina, 'Dina', score: 5),
          wireForwardPerson(
            _boris,
            'Boris',
            description: 'bike trips',
            score: 20,
          ),
          wireForwardPerson(
            _lena,
            'Lena',
            description: 'bike rentals',
            score: 99,
          ),
          wireForwardPerson(_bond, 'Bike Club', score: 2),
        ]
        ..rank = (_) => [_dina, _alex, _boris];
      w.quotes[_dina] = searchQuote(_author, _quote);
      await w.open(t, () async {
        await _type(t, 'bike');
        _sections(t, [_name, _bond, _alex, _help, _dina, _boris, _lena]);
        expect(_text(_quote), findsOneWidget);
        expect(_text(_author.displayName), findsOneWidget);
        expect(_text('semantic'), findsNothing);
        expect(_text('Related'), findsNothing);
      });
    },
  );

  testWidgets(
    'server then lineage appear once before New, direct, through and wider rows',
    (t) async {
      final now = DateTime.now()
          .toUtc()
          .subtract(const Duration(hours: 1))
          .toIso8601String();
      final w = _Wire()
        ..people = [
          wireForwardPerson(_alex, 'Alex'),
          wireForwardPerson(_dina, 'Dina')..['mutual_since'] = now,
          wireForwardPerson(
            _boris,
            'Boris',
            kind: 'via_connection',
            viaName: 'Sam',
          ),
          wireForwardPerson(_lena, 'Lena', kind: 'wider'),
          wireForwardPerson('new', 'New friend')..['mutual_since'] = now,
          wireForwardPerson('low', 'Low', score: 5),
          wireForwardPerson('high', 'High', score: 80),
          wireForwardPerson(
            'via',
            'Via',
            kind: 'via_connection',
            viaName: 'Sam',
          ),
          wireForwardPerson('far', 'Far', kind: 'wider'),
        ]
        ..suggested.addAll([_lena, _alex])
        ..rank = (_) => [_dina, _alex, _boris];
      await w.open(t, () async {
        await _tap(t, find.byKey(ForwardRecipientPicker.widerExpanderKey));
        _sections(t, [
          _help,
          _dina,
          _alex,
          _boris,
          _lena,
          ForwardRecipientPicker.newSectionKey,
          'new',
          _direct,
          'high',
          'low',
          ForwardRecipientPicker.throughSectionKey,
          'via',
          ForwardRecipientPicker.widerSectionKey,
          'far',
        ]);
      });
    },
  );

  testWidgets(
    'a wider network right below Can help has its own header',
    (t) async {
      final w = _Wire()
        ..people = [
          wireForwardPerson(_dina, 'Dina', kind: 'wider'),
          wireForwardPerson(_boris, 'Boris', kind: 'wider'),
        ]
        ..rank = (_) => [_dina];
      await w.open(t, () async {
        _sections(t, [
          _help,
          _dina,
          ForwardRecipientPicker.widerSectionKey,
          _boris,
        ]);
      });
    },
  );

  testWidgets(
    'loading, replacing and refreshing suggestions preserve only explicit picks',
    (t) async {
      final w = _Wire()..rank = (q) => q.isEmpty ? [_dina] : [_boris];
      await w.open(t, () async {
        expect(w.cubit.state.selectedIds, isEmpty);
        await _tap(t, forwardRow(_dina));
        expect(w.cubit.state.selectedIds, {_dina});
        await _type(t, _word);
        expect(w.cubit.state.selectedIds, {_dina});
        w.rank = (_) => [_lena];
        w.refresh();
        await _pause(t);
        expect(w.cubit.state.selectedIds, {_dina});
        expect(w.requests.map(_query), ['', _word, _word]);
        _sections(t, [_help, _lena]);
      });
    },
  );

  testWidgets(
    'follow-up keeps just its lineage auto-selection alongside new suggestions',
    (t) async {
      final w = _Wire()
        ..suggested.addAll([_alex, _lena])
        ..preselect = _alex;
      await w.open(t, () async {
        expect(w.cubit.state.selectedIds, {_alex});
        expect(w.requests, isNotEmpty);
        expect((await forwardListed(t)).take(2), [_dina, _boris]);
      });
    },
  );

  testWidgets('candidate loading never requests capability labels', (t) async {
    final w = _Wire();
    await w.open(t, () async {
      expect(forwardRow(_alex), findsOneWidget);
      expect(w.labelReads, isEmpty);
    });
  });
  testWidgets(
    'Can help shows attributed words inline; only the avatar opens details',
    (t) async {
      final w = _withAlex();
      w.people[1] = wireForwardPerson(
        _alex,
        'Alex Green',
        kind: 'via_connection',
        viaName: 'Sam',
      );
      await w.open(t, () async {
        final row = forwardRow(_alex);
        final name = find.descendant(
          of: row,
          matching: find.text('Alex Green'),
        );
        expect(name, findsOneWidget);
        for (final s in [_quote, _author.displayName]) {
          expect(find.descendant(of: row, matching: _text(s)), findsOneWidget);
        }
        for (final s in [
          'semantic',
          'Related',
          'Closest statements',
        ]) {
          expect(_text(s), findsNothing);
        }
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        final entries = find.byType(Overlay).evaluate().length;
        final before = t
            .widgetList<RichText>(find.byType(RichText))
            .map((r) => r.text.toPlainText())
            .toList();
        await mouse.moveTo(t.getCenter(name));
        await _pause(t);
        expect(find.byType(Overlay), findsNWidgets(entries));
        expect(
          t
              .widgetList<RichText>(find.byType(RichText))
              .map((r) => r.text.toPlainText()),
          before,
        );
        expect(_sheet, findsNothing);
        await _tap(t, _avatar(_alex));
        expect(w.cubit.state.selectedIds, isEmpty);
        expect(_sheet, findsOneWidget);
        expect(w.sentNamed('ForwardCandidateContextFetch'), isNotEmpty);
        expect(
          find.descendant(of: _sheet, matching: _text('Alex Green')),
          findsWidgets,
        );
        for (final s in [_quote, _author.displayName]) {
          expect(
            find.descendant(of: _sheet, matching: _text(s)),
            findsOneWidget,
          );
        }
      }, size: kWideForwardSurface);
    },
  );

  for (final (locale, query, source, label) in const [
    (Locale('ru'), 'ui', null, 'Ваша запись'),
    (_en, 'тестировка', 'published', 'Your statement'),
    (Locale('ru'), 'проверка', 'ownNote', 'Ваша личная заметка'),
    (Locale('ru'), 'интерфейс', 'ownUnapproved', 'Ваша запись · Не одобрена'),
    (_en, 'auditing', 'ownNote', 'Your private note'),
    (_en, 'interface', 'ownUnapproved', 'Your review · Not approved'),
  ]) {
    testWidgets('Can help attributes the viewer’s own quote for $query', (
      t,
    ) async {
      const text = 'Тестировщик UI';
      final w = _Wire()
        ..quotes[_alex] = {
          ...searchQuote(forwardViewer, text),
          'source': ?source,
        }
        ..rank = (q) => q == query ? [_alex] : [];
      await w.open(
        t,
        () async {
          await t.enterText(_search, query);
          await _pause(t);
          _sections(t, [_help, _alex]);
          for (final item in [_text(text), find.text(label)]) {
            expect(
              find.descendant(of: forwardRow(_alex), matching: item),
              findsOneWidget,
            );
          }
          await _tap(t, _avatar(_alex));
          for (final item in [_text(text), find.text(label)]) {
            expect(find.descendant(of: _sheet, matching: item), findsOneWidget);
          }
          expect(
            find.descendant(
              of: _sheet,
              matching: _text(forwardViewer.displayName),
            ),
            findsNothing,
          );
          expect(t.takeException(), isNull);
        },
        size: _phone,
        locale: locale,
      );
    });
  }

  testWidgets(
    'a self-description is labelled and never reused for a match without a quote',
    (t) async {
      final w = _withAlex();
      w.quotes[_alex] = searchQuote(
        const Profile(id: _alex, displayName: 'Alex Green'),
        _quote,
      );
      await w.open(t, () async {
        expect(_text(_quote), findsOneWidget);
        await _tap(t, _avatar(_alex));
        expect(w.cubit.state.selectedIds, isEmpty);
        expect(
          find.descendant(of: _sheet, matching: _text(_quote)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: _sheet, matching: _text('Self-description')),
          findsOneWidget,
        );
        Navigator.of(t.element(_sheet)).pop();
        await t.pumpAndSettle();
        await _tap(t, _avatar(_dina));
        expect(_sheet, findsOneWidget);
        expect(
          find.descendant(of: _sheet, matching: _text('Self-description')),
          findsNothing,
        );
        expect(
          find.descendant(of: _sheet, matching: _text(_quote)),
          findsNothing,
        );
        expect(_text('keyword'), findsNothing);
        expect(_text('Statement'), findsNothing);
        expect(_text('No statement'), findsNothing);
        expect(w.cubit.state.selectedIds, isEmpty);
      });
    },
  );

  for (final loss in [
    'quote removed',
    'statement withdrawn',
    'person removed',
    'refresh failed',
  ]) {
    testWidgets(
      'relationship refresh: $loss drops cached evidence but preserves the recipient and note',
      (t) async {
        final w = _withAlex();
        await w.open(t, () async {
          await _tap(t, forwardCheckbox(_alex));
          await _writeNote(t, _alex);
          await _tap(t, _avatar(_alex));
          expect(_sheet, findsOneWidget);
          expect(
            find.descendant(of: _sheet, matching: _text(_quote)),
            findsOneWidget,
          );
          expect(
            find.descendant(of: _sheet, matching: _text(_author.displayName)),
            findsOneWidget,
          );
          // The server announces a withdrawal as a change of the profile.
          final withdrawn = loss == 'statement withdrawn';
          if (loss == 'quote removed' || withdrawn) w.quotes.clear();
          if (loss == 'person removed') w.rank = (_) => [_dina];
          if (loss == 'refresh failed') w.failed = true;
          w.refresh(
            withdrawn
                ? RealtimeEntityKind.profile
                : RealtimeEntityKind.relationship,
          );
          await _pause(t);
          expect(w.requests.map(_query), ['', '']);
          expect(_sheet, findsOneWidget);
          expect(_text(_quote), findsNothing);
          expect(_text(_author.displayName), findsNothing);
          Navigator.of(t.element(_sheet)).pop();
          await t.pumpAndSettle();
          if (loss == 'person removed') {
            _sections(t, [_help, _dina, _direct, _boris, _alex, _lena]);
          } else if (loss == 'quote removed' || withdrawn) {
            _sections(t, [_help, _alex, _dina, _direct, _boris, _lena]);
          } else {
            _sections(t, [_direct, _boris, _alex, _lena, _dina]);
          }
          // Recreate the card from the cubit's retained state. Hiding only the
          // open copy must not leave the old quote available to a new card.
          await _tap(t, _avatar(_alex));
          expect(_sheet, findsOneWidget);
          expect(_text(_quote), findsNothing);
          expect(_text(_author.displayName), findsNothing);
          Navigator.of(t.element(_sheet)).pop();
          await t.pumpAndSettle();
          expect(w.cubit.state.selectedIds, {_alex});
          expect(w.cubit.state.perRecipientNotes, {_alex: _note});
          await _send(t, w, _alex, note: true);
        }, size: const Size(400, 1000));
      },
    );
  }

  for (final outage in ['timeout', 'GraphQL error']) {
    testWidgets(
      outage == 'timeout'
          ? 'ordinary choices work while suggestions are pending and a bond-only send survives timeout'
          : 'a GraphQL error leaves lineage, name and description search and bond-only send usable',
      (t) async {
        final gate = Completer<void>();
        final data = bondOnlyUserWire(id: _bond, name: 'Clara Bond');
        final bond =
            (data['forwardCandidates'] as List).single as Map<String, dynamic>;
        final w = _Wire()
          ..suggested.add(_lena)
          ..waits[''] = gate;
        w.people.add(bond..['description'] = 'mends violins');
        if (outage == 'timeout') {
          w.timedOut = true;
        } else {
          w.failed = true;
        }
        await w.open(t, () async {
          expect(forwardRow(_lena), findsOneWidget);
          await _tap(t, forwardRow(_dina));
          expect(w.cubit.state.selectedIds, {_dina});
          await _tap(t, forwardRow(_dina));
          gate.complete();
          await _pause(t);
          expect(find.byType(ScreenLoadErrorPanel), findsNothing);
          expect(find.byKey(_help), findsOneWidget);
          expect((await forwardListed(t)).first, _lena);
          await _type(t, 'clara');
          _sections(t, [_name, _bond]);
          await _type(t, 'violins');
          _sections(t, [_help, _bond]);
          expect(find.byType(ScreenLoadErrorPanel), findsNothing);
          await _tap(t, forwardRow(_bond));
          await _writeNote(t, _bond);
          await _send(t, w, _bond, note: true);
          expect(w.requests.map(_query), ['', 'clara', 'violins']);
        }, size: const Size(400, 1100));
      },
    );
  }

  for (final status in ['degraded', 'disabled']) {
    testWidgets(
      '$status meaning search keeps the returned keyword matches under Can help',
      (t) async {
        final w = _Wire()..availability = status;
        await w.open(t, () async {
          await _type(t, _word);
          _sections(t, [_help, _dina, _boris]);
          expect(find.byType(ScreenLoadErrorPanel), findsNothing);
        });
      },
    );
  }

  testWidgets(
    'ForwardBeacon sends only the chosen recipient and sender note, never search or evidence',
    (t) async {
      final w = _withAlex();
      await w.open(t, () async {
        await _type(t, _word);
        _sections(t, [_help, _alex, _dina]);
        await _tap(t, forwardRow(_alex));
        await _writeNote(t, _alex);
        final vars = await _send(t, w, _alex, note: true);
        expect({...vars}..removeWhere((_, v) => v == null), {
          'beaconId': forwardRequestId,
          'recipientIds': [_alex],
          'perRecipientNotes': jsonEncode({_alex: _note}),
        });
        for (final secret in [
          _word,
          _quote,
          _author.displayName,
          _author.id,
          'semantic',
        ]) {
          expect(jsonEncode(vars), isNot(contains(secret)));
        }
      }, size: const Size(400, 1000));
    },
  );

  for (final lang in ['en', 'ru']) {
    testWidgets(
      '375x667 $lang: both groups fit and Select is reachable past a long attributed statement',
      (t) async {
        final statement = List.filled(
          12,
          'Ремонтирует старые велосипеды и обучает новичков.',
        ).join(' ');
        final w = _withAlex()..quotes[_alex] = searchQuote(_author, statement);
        w.people.add(wireForwardPerson(_bond, 'Bike Club'));
        await w.open(
          t,
          () async {
            await _type(t, 'bike');
            expect(
              find.text(lang == 'en' ? 'By name' : 'По имени'),
              findsOneWidget,
            );
            expect(
              find.text(lang == 'en' ? 'Can help' : 'Могут помочь'),
              findsOneWidget,
            );
            expect(await forwardListed(t), [_bond, _alex, _dina]);
            expect(t.takeException(), isNull);
            await revealInForwardList(t, _avatar(_alex));
            await _tap(t, _avatar(_alex));
            expect(w.cubit.state.selectedIds, isEmpty);
            expect(
              find.descendant(of: _sheet, matching: _text(statement)),
              findsOneWidget,
            );
            expect(
              find.descendant(of: _sheet, matching: _text(_author.displayName)),
              findsOneWidget,
            );
            expect(t.takeException(), isNull);
            final select = find.descendant(
              of: _sheet,
              matching: find.text(lang == 'en' ? 'Select' : 'Выбрать'),
            );
            await _tap(t, select);
            expect(w.cubit.state.selectedIds, {_alex});
            expect(t.takeException(), isNull);
          },
          size: _phone,
          locale: Locale(lang),
        );
      },
    );
  }

  testWidgets(
    'a new Request asks again for its edited draft and keeps the selected recipient',
    (t) async {
      final editor = _Editor();
      final wire = editor.wire;
      await withCopyEditor(t, editor, (router) async {
        await openNewEditor(t, router, BeaconKind.request);
        await t.enterText(requestTitleField, _title);
        await t.enterText(
          requestDescriptionField,
          'To fix the roof on Saturday.',
        );
        await settleEditor(t);
        await _recipients(t, suggested: _dina);
        expect(wire.defaultQuery, '$_title To fix the roof on Saturday.');
        final first = await forwardListed(t);
        await _tap(t, forwardRow(_alex));
        await _tap(t, editorCloseControl(t));
        await t.enterText(requestTitleField, 'Bring a bicycle');
        await settleEditor(t);
        await _recipients(t, suggested: _boris);
        final state = BlocProvider.of<ForwardCubit>(
          t.element(find.byType(ForwardRecipientPicker)),
        ).state;
        expect(state.selectedIds, {_alex});
        expect(editor.title, 'Bring a bicycle');
        expect(wire.requests.map((r) => r.variables['beaconId']), [
          savedRequestId,
          savedRequestId,
        ]);
        expect(wire.requests.map(_query), ['', '']);
        expect(first, [_dina, _boris, _alex, _lena]);
        _sections(t, [_help, _boris, _direct, _alex, _lena, _dina]);
      }, onOperation: wire.observe);
    },
  );

  testWidgets(
    'Post composer, picker and member invites preserve local search, order and availability without Request ranking',
    exercisePostPickers,
  );
}

/// Shared journey for neighbouring recipients, including the composer.
Future<void> exercisePostPickers(
  WidgetTester t, {
  VoidCallback? checkDisclosure,
}) async {
  final editor = _Editor(post: true);
  await withCopyEditor(t, editor, (router) async {
    await openNewEditor(t, router, BeaconKind.post);
    await t.enterText(postBodyField, 'A short Post');
    await settleEditor(t);
    await _recipients(t, post: true);
    await _checkPost(t);
    checkDisclosure?.call();
  }, onOperation: editor.wire.observe);
  expect(editor.wire.requests, isEmpty);
  // The Post paths already exclude suggestions today; exercise them
  // before checking that the picker also stops fetching legacy labels.
  final w = _Wire()
    ..post = true
    ..people = _postPeople();
  await w.open(t, () async {
    expect(w.cubit.state.beacon!.kind, BeaconKind.post);
    await _checkPost(t);
    checkDisclosure?.call();
    expect(w.requests, isEmpty);
    final invite = ForwardCubit(
      beaconId: '',
      budPostId: forwardRequestId,
      targetProfile: ForwardTargetProfile.postBudInvite,
      embedded: true,
      effects: w.effects,
      forwardCase: w.forwardCase,
    );
    addTearDown(invite.close);
    await t.pumpWidget(const SizedBox.shrink());
    await pumpForwardTransparencyPage(
      t,
      cubit: invite,
      picker: const Scaffold(
        body: ForwardRecipientPicker(
          beaconId: '',
          embedded: true,
          copyProfile: ForwardTargetProfile.postBudInvite,
        ),
      ),
    );
    await _pause(t);
    expect(await forwardListed(t), [_dina, _boris]);
    expect(forwardRow(_alex), findsNothing);
    expect(invite.state.selectedIds, isEmpty);
    await _tap(t, forwardRow(_dina));
    expect(invite.state.selectedIds, {_dina});
    await _type(t, 'bor');
    expect(await forwardListed(t), [_boris]);
    await _tap(t, forwardRow(_boris));
    expect(invite.state.selectedIds, {_dina, _boris});
    checkDisclosure?.call();
    expect(w.requests, isEmpty);
    expect(w.labelReads, isEmpty);
  });
}
