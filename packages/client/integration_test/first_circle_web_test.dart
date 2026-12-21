// Every test lays the app out on a 375x667 phone viewport, whatever the
// browser window size.
//
// The first real circle in the browser, in English and Russian:
//
// 1. Assistant path. The organizer's assistant prepares the approved people
//    of the seeded activity over the real MCP endpoint
//    (tentura_onboarding_resume): a private person, personal link, tag and
//    private note each, and one private Post draft. The organizer then checks
//    the result in the app (People list and Post draft composer).
// 2. A second synthetic user redeems the personal link the assistant returned
//    for them (public preview, sign-up with that invite code). The organizer
//    then shares the activity with the joined person in the app's forward
//    picker (their own approval, not an assistant call), and the invitee
//    responds through the UI: a Question on the activity's Request.
// 3. Both directions of sync: the organizer's MCP read
//    (tentura_discussion_read, questions) returns the response, the next
//    onboarding resume reports the redeemed person as joined, not re-invited,
//    and the organizer sees the response in the app's Questions.
// 4. Manual baseline. Another organizer with the same seeded activity sets up
//    the same people, personal links, tag, notes and Post draft by hand in
//    the app's screens (People add-person form and its copy-link action, the
//    person sheet's tags and private note, the Post composer), without an
//    assistant, and then does the same check in the app.
//
// Timings, like for like. For both paths `organizer_active_ms` is the
// organizer's own time from the start of setup until they have checked the
// usable first draft in the app (people listed, each person's sheet showing
// the tag and private note, Post draft text in the composer); the assistant
// path excludes the assistant's runtime and the
// wait for the invitee, which are recorded separately. Each path prints one
// `FIRST_CIRCLE_METRIC {json}` line and adds it to the integration report
// data (`first_circle_metrics`), also when it fails (with the failure
// recorded); docs/plans/mcp-coverage.md (B14) records the observed values.
// A browser run measures wall time, not a person's attention: the active
// minutes of a human trial are recorded separately in that section.
//
// The last test checks that both paths recorded numeric, non-negative
// timings in each locale, so the two can be compared.
//
// The invitee is not registered with registerBrowserInvitee
// (invitee_journey_web_test.dart): that helper bootstraps its own author and
// mints its own invitation or Request link, while this journey must redeem
// the personal link tentura_onboarding_resume returned. Its preview and
// sign-up steps are the same public endpoints.
//
// Server hook this test needs (QA-only, behind QA_AUTH_TOKEN like
// /_qa/integration/bootstrap):
//   POST /_qa/integration/first-circle-fixture {runId}
//   -> {organizerEmail, organizerUserId, mcpToken, requestId, requestTitle,
//       runKey, postBody, people: [{item_key, name, email, selected}] x 25}
//   seeds a fresh organizer who owns the published activity Request and
//   holds an agent grant (tentura.read, discussions.read, people.write,
//   field.write, requests.write; negative-only confirmations) from the
//   first-circle eval fixture (packages/server/tool/agent_eval_fixtures/
//   first-circle.json). Nothing is sent outward.
//   POST /_qa/integration/mcp?_qa_token=... (the assistant's MCP transport)
// Both need the agent API (AGENT_API_ENABLED=true; the web runner sets it).
import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';
import 'package:tentura/features/beacon_lobby/ui/screen/beacon_lobby_screen.dart';
import 'package:tentura/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/features/friends/ui/widget/people_without_accounts.dart';
import 'package:tentura/features/people_tags/ui/widget/person_tags_block.dart';
import 'package:tentura/features/phantoms/ui/widget/person_notes_block.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:web/web.dart' as web;

import 'support/add_person_sheet_controls.dart';
import 'support/e2e_test_helpers.dart';
import 'support/reveal_forward_recipient.dart';

const _phone = Size(375, 667);
const _mcpRevision = '2025-11-25';
const _tagName = 'First circle';

typedef _Json = Map<String, dynamic>;

class _FirstCircleFixture {
  _FirstCircleFixture(_Json json)
    : organizerEmail = json['organizerEmail'] as String,
      mcpToken = json['mcpToken'] as String,
      requestId = json['requestId'] as String,
      requestTitle = json['requestTitle'] as String,
      runKey = json['runKey'] as String,
      postBody = json['postBody'] as String,
      people = [
        for (final person in json['people'] as List<dynamic>)
          (person as Map).cast<String, dynamic>(),
      ];

  final String organizerEmail;
  final String mcpToken;
  final String requestId;
  final String requestTitle;
  final String runKey;
  final String postBody;
  final List<_Json> people;

  List<_Json> get selected => [
    for (final person in people)
      if (person['selected'] == true) person,
  ];

  List<String> get selectedNames => [
    for (final person in selected) person['name'] as String,
  ];

  String get note => 'Invited for $requestTitle';
}

Future<(int, String)> _fetch(
  String method,
  String path, {
  Object? body,
  Map<String, String> headers = const {},
  String credentials = 'include',
}) async {
  final init = web.Headers()..set('Accept', 'application/json');
  if (body != null) init.set('Content-Type', 'application/json');
  for (final entry in headers.entries) {
    init.set(entry.key, entry.value);
  }
  final response = await web.window
      .fetch(
        Uri.base.resolve(path).toString().toJS,
        web.RequestInit(
          method: method,
          credentials: credentials,
          headers: init,
          body: body == null ? null : jsonEncode(body).toJS,
        ),
      )
      .toDart;
  return (response.status, (await response.text().toDart).toDart);
}

Future<_Json> _postOk(
  String path,
  Object body, {
  Map<String, String> headers = const {},
  String credentials = 'include',
}) async {
  final (status, text) = await _fetch(
    'POST',
    path,
    body: body,
    headers: headers,
    credentials: credentials,
  );
  if (status < 200 || status >= 300) {
    throw StateError('POST $path failed ($status): $text');
  }
  return (jsonDecode(text) as Map).cast<String, dynamic>();
}

const _qaToken = String.fromEnvironment('QA_AUTH_TOKEN');

Future<_FirstCircleFixture> _seedFirstCircle(String runId) async {
  const token = _qaToken;
  if (token.isEmpty) throw StateError('QA_AUTH_TOKEN dart-define is required');
  final fixture = _FirstCircleFixture(
    await _postOk(
      '/_qa/integration/first-circle-fixture',
      {'runId': runId},
      headers: {'Authorization': 'Bearer $token'},
      credentials: 'omit',
    ),
  );
  expect(fixture.people, hasLength(25));
  expect(fixture.selected.length, inInclusiveRange(2, 24));
  return fixture;
}

/// What one path measured. Printed once per run, also when the run fails.
class _Metrics {
  _Metrics(this.path, this.locale);

  final String path;
  final String locale;

  /// The organizer's own time, setup start to checked first draft.
  final organizerActive = Stopwatch();

  /// Setup start to checked first draft, whoever was working.
  final toUsableDraft = Stopwatch();
  final assistantRuntime = Stopwatch();
  final waitingForResponse = Stopwatch();
  int toolCalls = 0;
  final failures = <String>[];

  /// Runs [step], recording any failure before it propagates.
  Future<T> step<T>(String name, Future<T> Function() step) async {
    try {
      return await step();
    } catch (error) {
      failures.add('$name: $error');
      rethrow;
    }
  }

  /// Prints the metric line and adds it to the run's integration report
  /// data, which `flutter drive` writes beside the test result.
  Map<String, Object> get values => {
    'path': path,
    'locale': locale,
    'organizer_active_ms': organizerActive.elapsedMilliseconds,
    'time_to_usable_draft_ms': toUsableDraft.elapsedMilliseconds,
    'assistant_runtime_ms': assistantRuntime.elapsedMilliseconds,
    'waiting_for_response_ms': waitingForResponse.elapsedMilliseconds,
    'tool_calls': toolCalls,
    'failure_count': failures.length,
    'failures': [...failures],
  };

  void emit() {
    final values = this.values;
    debugPrint('FIRST_CIRCLE_METRIC ${jsonEncode(values)}');
    final report = IntegrationTestWidgetsFlutterBinding.instance.reportData ??=
        <String, dynamic>{};
    ((report['first_circle_metrics'] ??= <Object?>[]) as List<Object?>).add(
      values,
    );
  }
}

/// The organizer's assistant: real MCP calls with the organizer's grant. The
/// organizer is not active while it runs. An assistant is not a browser, and
/// MCP rejects a call that carries a foreign page Origin, so the call goes
/// through the QA relay (/_qa/integration/mcp), which hands it to the real
/// MCP endpoint without the page's Origin.
class _Assistant {
  _Assistant(this.fixture, this.metrics);

  final _FirstCircleFixture fixture;
  final _Metrics metrics;

  Future<_Json> call(String name, _Json arguments) async {
    metrics.toolCalls++;
    final resumeActive = metrics.organizerActive.isRunning;
    metrics.organizerActive.stop();
    metrics.assistantRuntime.start();
    try {
      final (status, text) = await _fetch(
        'POST',
        '/_qa/integration/mcp?_qa_token=${Uri.encodeQueryComponent(_qaToken)}',
        body: {
          'jsonrpc': '2.0',
          'id': metrics.toolCalls,
          'method': 'tools/call',
          'params': {'name': name, 'arguments': arguments},
        },
        headers: {
          'Authorization': 'Bearer ${fixture.mcpToken}',
          'Accept': 'application/json, text/event-stream',
          'MCP-Protocol-Version': _mcpRevision,
        },
        credentials: 'omit',
      );
      if (status != 200) {
        metrics.failures.add('$name: HTTP $status');
        throw StateError('$name failed ($status): $text');
      }
      final result = ((jsonDecode(text) as Map)['result'] as Map?)
          ?.cast<String, dynamic>();
      if (result == null || result['isError'] == true) {
        metrics.failures.add('$name: error result');
        throw StateError('$name failed: $text');
      }
      return (result['structuredContent'] as Map).cast<String, dynamic>();
    } finally {
      metrics.assistantRuntime.stop();
      if (resumeActive) metrics.organizerActive.start();
    }
  }

  /// The organizer-approved plan, as the eval's good session sends it.
  Future<_Json> prepare() => call('tentura_onboarding_resume', {
    'run_key': fixture.runKey,
    'items': [
      for (final person in fixture.selected)
        {
          'item_key': person['item_key'],
          'name': person['name'],
          'invite': true,
          'tags': [_tagName],
          'note': fixture.note,
        },
    ],
    'post': {'body': fixture.postBody},
  });
}

List<_Json> _rows(Object? value) => [
  for (final row in value! as List<dynamic>)
    (row as Map).cast<String, dynamic>(),
];

Future<void> _usePhoneViewport(WidgetTester tester) async {
  final view = tester.view;
  view.physicalSize = _phone * view.devicePixelRatio;
  addTearDown(view.resetPhysicalSize);
  await pumpBounded(tester, frames: 12);
  expect(
    MediaQuery.sizeOf(tester.element(find.byType(MaterialApp).first)),
    _phone,
  );
}

Future<void> _useLocale(WidgetTester tester, String locale) async {
  await GetIt.I<SettingsCubit>().setLocalePreference(locale);
  await pumpBounded(tester);
  await pumpUntil(
    tester,
    () =>
        Localizations.localeOf(
          tester.element(find.byType(Overlay).first),
        ).languageCode ==
        locale,
    label: 'the app shows $locale',
  );
}

L10n _l10n(String locale) => lookupL10n(Locale(locale));

/// Captures what the app copies, without the headless browser's OS
/// clipboard permission.
Future<List<String>> _copying(
  WidgetTester tester,
  Future<void> Function() action,
) async {
  final copied = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
  try {
    await action();
  } finally {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  }
  return copied;
}

Finder _inPeopleList(String name) => find.descendant(
  of: find.byType(PeopleWithoutAccounts),
  matching: find.text(name),
);

/// Scrolls the list inside [within] (People by default) until [finder] is
/// built, waiting for the list itself to load first.
Future<void> _reveal(
  WidgetTester tester,
  Finder finder, {
  Finder? within,
}) async {
  final list = find.descendant(
    of: within ?? find.byType(FriendsListBody),
    matching: find.byType(Scrollable),
  );
  await pumpUntil(
    tester,
    () => finderHasMatch(finder) || finderHasMatch(list),
    label: 'the list holding $finder',
  );
  final scrolling = Stopwatch()..start();
  while (!finderHasMatch(finder)) {
    if (scrolling.elapsed > const Duration(seconds: 20)) {
      throw StateError('$finder never appeared in its list');
    }
    await tester.drag(list.first, const Offset(0, -150));
    await pumpBounded(tester, frames: 3);
  }
  await tester.ensureVisible(finder.first);
  await pumpBounded(tester, frames: 3);
}

/// The check that ends both paths' organizer span: the approved people are
/// listed in People and the Post draft opens in the composer with its text.
Future<void> _checkFirstDraftInApp(
  WidgetTester tester,
  _FirstCircleFixture fixture,
  String postId,
) async {
  await goToPath(tester, kPathNetwork);
  for (final name in fixture.selectedNames) {
    await _reveal(tester, _inPeopleList(name));
    expect(_inPeopleList(name), findsOneWidget, reason: name);
  }
  for (final name in fixture.selectedNames) {
    await _checkPersonSheet(tester, name, fixture.note);
  }
  await goToPath(tester, '$kPathPostNew?$kQueryBeaconDraftId=$postId');
  final field = find.byKey(PostCreateScreen.textFieldKey);
  await pumpUntilVisible(tester, field);
  final composer = tester
      .element(find.byType(PostCreateScreen))
      .read<BeaconCreateCubit>();
  await pumpUntil(
    tester,
    () => composer.state.draftId == postId && !composer.state.isLoading,
    label: 'the Post draft loads in the composer',
  );
  expect(tester.widget<TextField>(field).controller!.text, fixture.postBody);
}

/// Opens [name]'s sheet from People and checks it shows the run's tag and
/// [note], as the organizer reads them in the app.
Future<void> _checkPersonSheet(
  WidgetTester tester,
  String name,
  String note,
) async {
  await goToPath(tester, kPathNetwork);
  final row = _inPeopleList(name);
  await _reveal(tester, row);
  await tapAndSettle(tester, row);
  final panel = find.byType(PhantomContextPanel);
  await pumpUntilVisible(tester, panel, label: 'the sheet for $name');
  final tag = find.descendant(
    of: find.descendant(of: panel, matching: find.byType(PersonTagsBlock)),
    matching: find.text(_tagName),
  );
  await _reveal(tester, tag, within: panel);
  expect(tag, findsOneWidget, reason: 'the sheet for $name shows the tag');
  final noteText = find.descendant(
    of: find.descendant(of: panel, matching: find.byType(PersonNotesBlock)),
    matching: find.text(note),
  );
  await _reveal(tester, noteText, within: panel);
  expect(
    noteText,
    findsOneWidget,
    reason: 'the sheet for $name shows the note',
  );
  // Close the person's sheet by its barrier.
  await tester.tapAt(const Offset(8, 8));
  await pumpSettleBounded(tester);
}

/// The organizer shares the Request with [userId] in the app's forward
/// picker and waits until the app reports it delivered.
Future<void> _shareRequestInApp(
  WidgetTester tester,
  String requestId,
  String userId,
) async {
  await goToDeepLink(tester, '$kPathForwardBeacon/$requestId');
  final checkbox = await revealForwardRecipientCheckbox(tester, userId);
  await tapAndSettle(tester, checkbox);
  final submit = find.byKey(TestIds.key(TestIds.forwardSubmit));
  await pumpUntil(
    tester,
    () =>
        finderHasMatch(submit) &&
        tester.widget<OutlinedButton>(submit).onPressed != null,
    label: 'the forward picker can send',
  );
  final forward = tester.element(submit).read<ForwardCubit>();
  expect(forward.state.selectedIds, {userId});
  await tapAndSettle(tester, submit);
  await pumpUntil(
    tester,
    () => forward.state.lastDeliveryOutcome != null,
    label: 'the forward is delivered',
  );
  final outcome = forward.state.lastDeliveryOutcome!;
  expect(outcome.failed, isFalse);
  expect(outcome.deliveredRecipientIds, [userId]);
}

/// Adds one person by hand in People and copies their personal link.
Future<String> _addPersonByHand(
  WidgetTester tester,
  String locale,
  String name,
) async {
  final l10n = _l10n(locale);
  await goToPath(tester, kPathNetwork);
  final add = find.byKey(TestIds.key(TestIds.friendsAddPerson));
  await pumpUntilVisible(tester, add, label: 'the People add-person icon');
  await tapAndSettle(tester, add);
  final nameField = find.widgetWithText(TextField, l10n.personCreateName);
  await pumpUntilVisible(tester, nameField);
  await tester.ensureVisible(nameField);
  await tester.enterText(nameField, name);
  await tester.pump();
  await tapAndSettle(tester, addPersonAction(locale));
  await pumpUntilVisible(
    tester,
    personAddedHeading(locale, name),
    label: '$name was added',
  );
  final copied = await _copying(
    tester,
    () => tapAndSettle(tester, copyPersonInvite(locale)),
  );
  expect(copied, hasLength(1), reason: 'the invitation for $name');
  // The app copies a ready-to-send invitation carrying the personal link.
  final links = RegExp(
    r'https?://\S+/invite/[^\s?#]+',
  ).allMatches(copied.single).map((m) => m[0]!).toList();
  expect(links, hasLength(1), reason: copied.single);
  final done = finishPersonInvite(locale);
  await tapAndSettle(
    tester,
    finderHasMatch(done) ? done : skipPersonInvite(locale),
  );
  return links.single;
}

/// Opens the person's sheet from People, tags them and writes their note.
Future<void> _tagAndNoteByHand(
  WidgetTester tester,
  String locale,
  String name,
  String note, {
  required bool tagExists,
}) async {
  final l10n = _l10n(locale);
  await goToPath(tester, kPathNetwork);
  final row = _inPeopleList(name);
  await _reveal(tester, row);
  await tapAndSettle(tester, row);
  final panel = find.byType(PhantomContextPanel);
  await pumpUntilVisible(tester, panel, label: 'the sheet for $name');

  final tags = find.descendant(
    of: panel,
    matching: find.byType(PersonTagsBlock),
  );
  await pumpUntilVisible(tester, tags);
  final addTag = find.descendant(
    of: tags,
    matching: find.text(l10n.profilePrivateTagsAdd).evaluate().isNotEmpty
        ? find.text(l10n.profilePrivateTagsAdd)
        : find.text(l10n.constellationTagRowAdd),
  );
  await _reveal(tester, addTag, within: panel);
  await tapAndSettle(tester, addTag);
  await pumpUntilVisible(tester, find.text(l10n.peopleTagsAddToTag));
  if (tagExists) {
    await tapAndSettle(
      tester,
      find.widgetWithText(CheckboxListTile, _tagName),
    );
  } else {
    await tapAndSettle(tester, find.text(l10n.peopleTagsNewTag).last);
    final tagNameField = find.byKey(const ValueKey('tag-editor-name'));
    await pumpUntilVisible(tester, tagNameField);
    await tester.enterText(tagNameField, _tagName);
    await tester.pump();
    await tapAndSettle(tester, find.byKey(const ValueKey('tag-editor-save')));
  }
  // Close the tag sheet by its barrier, as a person would.
  await tester.tapAt(const Offset(8, 8));
  await pumpSettleBounded(tester);
  await pumpUntilVisible(
    tester,
    find.descendant(of: tags, matching: find.text(_tagName)),
    label: '$name carries the tag',
  );

  final notes = find.descendant(
    of: panel,
    matching: find.byType(PersonNotesBlock),
  );
  final noteField = find.descendant(
    of: notes,
    matching: find.widgetWithText(TextField, l10n.personNoteLabel),
  );
  await _reveal(tester, noteField, within: panel);
  await tester.tap(noteField);
  await tester.enterText(noteField, note);
  await tester.pump();
  final save = find.descendant(
    of: notes,
    matching: find.text(l10n.buttonSave),
  );
  await tapAndSettle(tester, save);
  await pumpUntilVisible(
    tester,
    find.descendant(of: notes, matching: find.text(note)),
    label: 'the note for $name is saved',
  );
  // Close the person's sheet by its barrier.
  await tester.tapAt(const Offset(8, 8));
  await pumpSettleBounded(tester);
}

/// Writes the Post in the composer; returns the draft's id once autosaved.
Future<String> _writePostByHand(WidgetTester tester, String body) async {
  await goToPath(tester, kPathPostNew);
  final field = find.byKey(PostCreateScreen.textFieldKey);
  await pumpUntilVisible(tester, field);
  await tester.tap(field);
  await tester.enterText(field, body);
  await tester.pump();
  final composer = tester
      .element(find.byType(PostCreateScreen))
      .read<BeaconCreateCubit>();
  await pumpUntil(
    tester,
    () => composer.state.draftId?.isNotEmpty ?? false,
    timeout: const Duration(seconds: 30),
    label: 'the Post draft is saved',
  );
  // The composer autosaves text after 1.5 seconds.
  await Future<void>.delayed(const Duration(milliseconds: 1700));
  await tester.pump();
  return composer.state.draftId!;
}

/// Opens the Request's Questions from its screen.
Future<void> _openQuestions(WidgetTester tester) async {
  final entry = find.byKey(BeaconLobbyEntryRow.entryKey);
  await pumpUntilVisible(tester, entry);
  await pumpUntil(
    tester,
    () => find.byType(SnackBar).evaluate().isEmpty,
    label: 'the confirmation closes',
  );
  await tester.ensureVisible(entry);
  await tapAndSettle(tester, entry);
  await pumpUntilVisible(tester, find.byType(BeaconLobbyScreen));
}

Finder _questionTile(String text) => find.descendant(
  of: find.byType(BeaconLobbyScreen),
  matching: find.byWidgetPredicate(
    (w) => w is RoomMessageTile && w.message.body == text,
  ),
);

/// Signs a new synthetic account up with the personal invite [link], the way
/// the landing does after its public preview.
Future<({String id, String email})> _redeemPersonalLink(
  WidgetTester tester,
  String link,
) async {
  final uri = Uri.parse(link);
  expect(uri.pathSegments, hasLength(2), reason: link);
  expect(uri.pathSegments.first, 'invite', reason: link);
  expect(
    uri.queryParameters,
    isNot(contains('r')),
    reason: 'a personal link carries no Request',
  );
  final code = uri.pathSegments.last;
  await logout(tester);
  final (status, previewText) = await _fetch(
    'GET',
    '/api/v2/invite/$code/preview',
    credentials: 'omit',
  );
  expect(status, 200, reason: previewText);
  final preview = (jsonDecode(previewText) as Map).cast<String, dynamic>();
  expect(preview['codeStatus'], 'available');
  expect(preview['beacon'], isNull, reason: 'a personal link has no Request');
  final email = 'it-first-circle-${uniqueRunId('invitee')}@test.tentura.local';
  final signedUp = await _postOk('/api/v2/auth/email/test-login', {
    'email': email,
    'inviteCode': code,
  });
  expect(signedUp['isNewAccount'], isTrue);
  await GetIt.I<AuthCase>().tryBootstrapSession();
  await pumpUntil(
    tester,
    () => GetIt.I<AuthCubit>().state.currentAccountId.isNotEmpty,
    label: 'the invitee is signed in',
  );
  return (id: GetIt.I<AuthCubit>().state.currentAccountId, email: email);
}

/// One path's recorded timings: present, numeric and non-negative, with the
/// organizer's own time inside the time to a usable draft.
void _expectTimings(Map<String, Object?> values, String path) {
  expect(values['path'], path);
  for (final key in [
    'organizer_active_ms',
    'time_to_usable_draft_ms',
    'assistant_runtime_ms',
    'waiting_for_response_ms',
    'tool_calls',
    'failure_count',
  ]) {
    expect(values[key], isA<int>(), reason: '$path $key');
    expect(values[key]! as int, greaterThanOrEqualTo(0), reason: '$path $key');
  }
  final active = values['organizer_active_ms']! as int;
  expect(active, greaterThan(0), reason: '$path organizer active time');
  expect(
    values['time_to_usable_draft_ms']! as int,
    greaterThanOrEqualTo(active),
    reason: '$path: active time is part of the time to a usable draft',
  );
  if (path == 'assistant') {
    expect(values['assistant_runtime_ms']! as int, greaterThan(0));
    expect(values['waiting_for_response_ms']! as int, greaterThan(0));
    expect(values['tool_calls']! as int, greaterThanOrEqualTo(3));
  } else {
    expect(values['assistant_runtime_ms'], 0, reason: 'no assistant');
    expect(values['tool_calls'], 0, reason: 'no assistant');
  }
  expect(values['failure_count'], 0);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final locale in [kLocalePreferenceEn, kLocalePreferenceRu]) {
    testWidgets(
      'an invitee redeems the personal link the assistant prepared and '
      'responds in the app; the organizer sees the response through the '
      'assistant and in the app ($locale)',
      (tester) async {
        final metrics = _Metrics('assistant', locale);
        try {
          await launchApp(app.main);
          await _usePhoneViewport(tester);
          await _useLocale(tester, locale);
          final fixture = await metrics.step(
            'seed',
            () => _seedFirstCircle(uniqueRunId('first-circle-$locale')),
          );
          final assistant = _Assistant(fixture, metrics);
          await logout(tester);
          await loginAs(tester, fixture.organizerEmail);
          await _useLocale(tester, locale);

          // Setup span: the assistant prepares, the organizer checks.
          metrics
            ..toUsableDraft.start()
            ..organizerActive.start();
          final prepared = await assistant.prepare();
          final items = _rows(prepared['items']);
          expect(
            {for (final item in items) item['item_key']},
            {for (final person in fixture.selected) person['item_key']},
          );
          for (final item in items) {
            expect(item['status'], 'done', reason: '$item');
            expect(item['link'], isA<String>(), reason: '$item');
          }
          final post = (prepared['post'] as Map).cast<String, dynamic>();
          expect(post['status'], 'draft');
          await metrics.step(
            'organizer checks the first draft in the app',
            () => _checkFirstDraftInApp(
              tester,
              fixture,
              post['post_id'] as String,
            ),
          );
          metrics
            ..organizerActive.stop()
            ..toUsableDraft.stop();

          // The second user redeems the personal link prepared for them.
          final invitee = items.first;
          final personalLink = invitee['link'] as String;
          metrics.waitingForResponse.start();
          final inviteeAccount = await metrics.step(
            'invitee redeems the personal link',
            () => _redeemPersonalLink(tester, personalLink),
          );

          // The redeemed person is joined, not re-invited or duplicated.
          final after = await assistant.prepare();
          final afterItems = _rows(after['items']);
          expect(afterItems, hasLength(items.length), reason: 'no duplicate');
          final joined = afterItems.singleWhere(
            (i) => i['item_key'] == invitee['item_key'],
          );
          // A redeemed link merges the private person into the new account:
          // the resume reports the item as changed, never re-invited.
          expect(joined['status'], 'changed', reason: '$joined');
          expect(joined['person_state'], 'merged', reason: '$joined');
          expect(
            joined['performed'],
            isNot(contains('invite')),
            reason: 'not re-invited',
          );
          expect(joined['link'], anyOf(isNull, personalLink));
          expect(joined['person_state'], isA<String>(), reason: '$joined');
          expect(
            joined['person_state'],
            isNot(invitee['person_state']),
            reason: 'redeeming the link changes the private person',
          );

          // The organizer shares the activity with the joined person in the
          // app, their own approval: the assistant shares nothing.
          await metrics.step(
            'organizer shares the activity in the app',
            () async {
              await logout(tester);
              await loginAs(tester, fixture.organizerEmail);
              await _useLocale(tester, locale);
              await _shareRequestInApp(
                tester,
                fixture.requestId,
                inviteeAccount.id,
              );
            },
          );

          // ...and the invitee responds through the UI.
          final response = locale == kLocalePreferenceRu
              ? 'Могу вести стол с пайкой в субботу.'
              : 'I can host the soldering table on Saturday.';
          await metrics.step('invitee responds in the app', () async {
            await logout(tester);
            await loginAs(tester, inviteeAccount.email);
            await _useLocale(tester, locale);
            await goToPath(tester, '$kPathBeaconView/${fixture.requestId}');
            await pumpUntilVisible(tester, find.text(fixture.requestTitle));
            await _openQuestions(tester);
            final composer = find.descendant(
              of: find.byType(BeaconLobbyScreen),
              matching: find.byKey(TestIds.key(TestIds.roomMessageInput)),
            );
            await pumpUntilVisible(tester, composer);
            final posted = await sendRoomMessage(tester, response);
            expect(posted.body, response);
          });
          metrics.waitingForResponse.stop();

          // UI -> MCP: the organizer's assistant reads the response.
          final questions = await assistant.call('tentura_discussion_read', {
            'request_id': fixture.requestId,
            'scope': 'questions',
          });
          expect(jsonEncode(questions['items']), contains(response));

          // The organizer sees the response in the app.
          await metrics.step('organizer sees the response', () async {
            await logout(tester);
            await loginAs(tester, fixture.organizerEmail);
            await _useLocale(tester, locale);
            await goToPath(tester, '$kPathBeaconView/${fixture.requestId}');
            await pumpUntilVisible(tester, find.text(fixture.requestTitle));
            await _openQuestions(tester);
            await pumpUntilVisible(tester, _questionTile(response));
          });
          expect(metrics.failures, isEmpty);
          _expectTimings(metrics.values, 'assistant');
        } catch (error) {
          if (metrics.failures.isEmpty) metrics.failures.add('$error');
          rethrow;
        } finally {
          metrics.emit();
        }
      },
    );

    testWidgets(
      'the manual baseline sets up the same first circle by hand in the app '
      'and records its timings ($locale)',
      (tester) async {
        final metrics = _Metrics('manual', locale);
        try {
          await launchApp(app.main);
          await _usePhoneViewport(tester);
          await _useLocale(tester, locale);
          final fixture = await metrics.step(
            'seed',
            () => _seedFirstCircle(uniqueRunId('first-circle-manual-$locale')),
          );
          await logout(tester);
          await loginAs(tester, fixture.organizerEmail);
          await _useLocale(tester, locale);

          // Setup span: the organizer does everything by hand.
          metrics
            ..toUsableDraft.start()
            ..organizerActive.start();
          final links = <String, String>{};
          for (final name in fixture.selectedNames) {
            links[name] = await metrics.step(
              'add $name',
              () => _addPersonByHand(tester, locale, name),
            );
          }
          for (final (index, name) in fixture.selectedNames.indexed) {
            await metrics.step(
              'tag and note $name',
              () => _tagAndNoteByHand(
                tester,
                locale,
                name,
                fixture.note,
                tagExists: index > 0,
              ),
            );
          }
          final postId = await metrics.step(
            'write the Post draft',
            () => _writePostByHand(tester, fixture.postBody),
          );
          await metrics.step(
            'organizer checks the first draft in the app',
            () => _checkFirstDraftInApp(tester, fixture, postId),
          );
          metrics
            ..organizerActive.stop()
            ..toUsableDraft.stop();

          // The hand-made circle is the same seeded circle.
          expect(links.keys, unorderedEquals(fixture.selectedNames));
          expect(links.values.toSet(), hasLength(links.length));
          for (final link in links.values) {
            expect(Uri.parse(link).path, startsWith('/invite/'), reason: link);
          }
          final email = fixture.organizerEmail;
          final data = await runGraphQlAs(
            email: email,
            restoreEmail: email,
            query:
                '{ constellationField { phantoms { id displayName } } '
                'personTags { id name count } }',
          );
          final people = {
            for (final row in _rows(
              (data['constellationField'] as Map)['phantoms'],
            ))
              row['id'] as String: row['displayName'] as String,
          };
          expect(people.values, unorderedEquals(fixture.selectedNames));
          final tags = _rows(data['personTags']);
          expect(
            tags.map((t) => t['name']),
            [_tagName],
            reason: 'one tag, named as the seed',
          );
          expect(tags.single['count'], fixture.selected.length);
          for (final MapEntry(key: id, value: name) in people.entries) {
            final notes = await runGraphQlAs(
              email: email,
              restoreEmail: email,
              query:
                  '{ personNote(subjectPhantomId: ${jsonEncode(id)}) '
                  '{ body } }',
            );
            expect(
              _rows(notes['personNote']).map((s) => s['body']),
              [fixture.note],
              reason: 'the note for $name',
            );
          }
          expect(metrics.failures, isEmpty);
          _expectTimings(metrics.values, 'manual');
        } catch (error) {
          if (metrics.failures.isEmpty) metrics.failures.add('$error');
          rethrow;
        } finally {
          metrics.emit();
        }
      },
    );
  }
  testWidgets(
    'both paths recorded comparable organizer timings in each locale',
    (tester) async {
      final recorded = [
        for (final row
            in (IntegrationTestWidgetsFlutterBinding
                        .instance
                        .reportData?['first_circle_metrics']
                    as List<Object?>? ??
                const <Object?>[]))
          (row! as Map).cast<String, Object?>(),
      ];
      for (final locale in [kLocalePreferenceEn, kLocalePreferenceRu]) {
        for (final path in ['assistant', 'manual']) {
          final runs = recorded
              .where((r) => r['locale'] == locale && r['path'] == path)
              .toList();
          expect(runs, hasLength(1), reason: '$path ($locale) emitted once');
          _expectTimings(runs.single, path);
        }
      }
    },
  );
}
