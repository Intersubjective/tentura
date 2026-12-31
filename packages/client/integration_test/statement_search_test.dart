// Real QA sessions, keyboard traversal, DOM semantics and browser history.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/block/data/gql/_g/block_user.req.gql.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/forward/data/gql/_g/forward_edges_fetch.req.gql.dart';
import 'package:tentura/features/forward/ui/widget/forward_send_form.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_statements_sliver.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/statement/data/gql/_g/statement_profile_list.req.gql.dart';
import 'package:tentura/features/statement/data/gql/_g/statement_review_detail.req.gql.dart';
import 'package:tentura/features/statement/domain/use_case/statement_session_case.dart';
import 'package:tentura/features/updates/ui/bloc/updates_feed_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/test_ids.dart';

import '../test/support/focus_resize.dart';
import '../test/support/keyboard_focus.dart';
import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart';
import 'support/reveal_forward_recipient.dart';
import 'support/statement_author_journey.dart' show browserIsEditing;
import 'support/statement_browser_support.dart';
import 'support/statement_subject_journey.dart' show touch;

const _author = 'Vera Weaver';
const _words = 'Vera saw this person repair a broken bicycle wheel.';
const _note = 'Thank you for bringing the spokes.';
const _query = 'bicycle wheel';
final _card = find.text('About you · Review requested');
final _review = find.text('Review');
final _editor = find.byType(EditableText);
final _wording = find.textContaining(_words, findRichText: true);
final _confirm = find.text('Approve and send note');
final _sheet = find.byType(TenturaSheetBody);
final _form = find.byType(ForwardSendForm);
Finder _key(String key) => find.byKey(TestIds.key(key));
Finder _inside(Finder root, Finder child) =>
    find.descendant(of: root, matching: child);

String _spoken() {
  final host = web.document.querySelector('flt-semantics-host');
  final labels = host?.querySelectorAll('[aria-label]');
  return [
    host?.textContent ?? '',
    for (var i = 0; i < (labels?.length ?? 0); i++)
      (labels!.item(i)! as web.Element).getAttribute('aria-label')!,
  ].join('\n');
}

void _forgotten(String text) {
  expect(
    find.textContaining(text, findRichText: true, skipOffstage: false),
    findsNothing,
  );
  expect(_spoken(), isNot(contains(text)));
}

void _realFocus() {
  final focus = FocusManager.instance.primaryFocus;
  expect(focus, isNotNull);
  expect(focus, isNot(isA<FocusScopeNode>()));
  expect(ModalRoute.of(focus!.context!)?.isCurrent, isTrue);
  expect(web.document.activeElement, isNotNull);
  expect(web.document.activeElement, isNot(web.document.body));
}

// Wait on the browser itself: Flutter frames pause in the hidden tab.
Future<void> _switchTabs(WidgetTester t) async {
  Future<web.Event> visibility(String state) => web.document.onVisibilityChange
      .firstWhere((_) => web.document.visibilityState == state)
      .timeout(const Duration(seconds: 6));
  final hidden = visibility('hidden');
  final other = web.window.open('about:blank', '_blank');
  try {
    await hidden;
    final visible = visibility('visible');
    other?.close();
    await visible;
  } finally {
    other?.close();
  }
  await pumpSettleBounded(t);
}

Future<void> _press(WidgetTester t, LogicalKeyboardKey key) async {
  await t.sendKeyEvent(key);
  await pumpSettleBounded(t);
}

bool _focused(Finder target) =>
    labelHasPrimaryFocus(target) || ownsPrimaryFocus(target);
Future<void> _tabTo(WidgetTester t, Finder target) async {
  await pumpUntilVisible(t, target);
  for (var i = 0; i < 50; i++) {
    if (_focused(target)) return;
    await _press(t, LogicalKeyboardKey.tab);
  }
  fail('Keyboard cannot reach $target');
}

Future<void> _activate(WidgetTester t, Finder target) async {
  await _tabTo(t, target);
  await _press(t, LogicalKeyboardKey.enter);
}

void _journey(
  String description,
  String run,
  Future<void> Function(WidgetTester, StatementBrowserSupport, StatementSeed)
  body, {
  bool pending = true,
}) {
  testWidgets(description, (t) async {
    // Leave framework exceptions for the test rather than draining them.
    final drain = e2eDrainExceptions;
    addTearDown(() => e2eDrainExceptions = drain);
    e2eDrainExceptions = false;
    final client = http.Client();
    addTearDown(client.close);
    final support = StatementBrowserSupport(
      client: client,
      pageOrigin: Uri.base,
      serverName: kServerName,
      qaToken: const String.fromEnvironment('QA_AUTH_TOKEN'),
    );
    await launchApp(app.main);
    final handle = t.ensureSemantics();
    try {
      await support.signOut();
      await support.withCleanup(() async {
        final seed = await support.seed(
          runId: uniqueRunId(run),
          statements: [
            SeedStatement(
              by: StatementSeedRole.author,
              about: StatementSeedRole.helper,
              text: _words,
              pending: pending,
            ),
          ],
        );
        await support.nameActor(seed.author, _author);
        await body(t, support, seed);
        expect(t.takeException(), isNull);
      });
    } finally {
      handle.dispose();
    }
  });
}

Future<void> _login(
  StatementBrowserSupport support,
  StatementActor reader,
) async {
  await support.switchTo(reader);
  await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceEn);
  await GetIt.I<StatementSessionCase>().refreshReviews();
}

Future<void> _open(WidgetTester t) async {
  await goToPath(t, kPathInbox);
  await pumpUntilVisible(t, _card);
  await _activate(t, _review);
  await pumpUntilVisible(t, _inside(_sheet, _wording));
  expect(
    _inside(_sheet, find.textContaining(_author, findRichText: true)),
    findsWidgets,
  );
}

Future<void> _write(WidgetTester t) async {
  await _activate(t, find.text('Add a note to $_author (optional)'));
  await _tabTo(t, _editor);
  await pumpUntil(t, browserIsEditing, label: 'DOM focus in the note');
  await t.enterText(_editor, _note);
  await t.pump();
  await _activate(t, find.text('Done'));
  expect(browserIsEditing(), isFalse);
  expect(find.text(_note), findsOneWidget);
}

Future<void> _decision(
  StatementBrowserSupport s,
  StatementSeed seed,
  String revision,
  String? decision,
) async {
  final data = await s.actAs(
    seed.helper,
    GStatementReviewDetailReq((b) => b.vars.revisionId = revision),
  );
  expect(data.statementReviewDetail.revisionId, revision);
  expect(data.statementReviewDetail.decision, decision);
}

Future<void> _withdraw(
  WidgetTester t,
  StatementBrowserSupport s,
  StatementActor reader, {
  Finder? attributionRoot,
}) async {
  expect(_wording, findsWidgets);
  expect(_spoken(), contains(_words));
  await s.withdrawBehind(reader);
  await pumpUntil(
    t,
    () => _wording.evaluate().isEmpty,
    label: 'withdrawn evidence disappears without navigation',
  );
  await pumpSettleBounded(t);
  _forgotten(_words);
  // Connection notifications and unrelated contacts may still name Vera.
  final author = find.textContaining(
    _author,
    findRichText: true,
    skipOffstage: false,
  );
  expect(
    attributionRoot == null
        ? find.text(_author, skipOffstage: false)
        : _inside(attributionRoot, author),
    findsNothing,
  );
  expect(_spoken(), isNot(contains('$_author: $_words')));
}

Future<void> _profile(WidgetTester t, StatementSeed seed) async {
  await goToPath(t, '$kPathProfileView/${seed.helper.userId}');
  final words = find.text(_words, skipOffstage: false);
  await pumpUntilVisible(t, words);
  await t.ensureVisible(words);
  await pumpSettleBounded(t);
  expect(_wording, findsWidgets);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  _journey(
    'Keyboard consent keeps the private note until approval; only the author reads it by touch',
    'consent',
    (t, s, seed) async {
      final reader = await _viewer(s, seed);
      await _login(s, seed.helper);
      final revision =
          GetIt.I<StatementSessionCase>().reviews.single.revisionId;
      await _open(t);
      expect(
        find.text(
          'The author will be notified of approval or decline. '
          'People who can see you both may see this on your profile, in search and when forwarding Requests, including via connected apps.',
        ),
        findsOneWidget,
      );
      await _write(t);
      await _decision(s, seed, revision, null);
      await _activate(t, find.text('Approve'));
      expect(_confirm, findsOneWidget);
      await _activate(t, find.text('Back'));
      expect(find.text(_note), findsOneWidget);
      await _decision(s, seed, revision, null);
      await _activate(t, find.text('Approve'));
      await _activate(t, _confirm);
      await pumpUntil(
        t,
        () => _card.evaluate().isEmpty,
        label: 'one approval closes the review',
      );
      await _decision(s, seed, revision, 'approved');
      await goToPath(t, kPathProfile);
      final mine = _inside(find.byType(ProfileStatementsSliver), _wording);
      await pumpUntilVisible(t, mine);
      await t.ensureVisible(mine);
      await pumpSettleBounded(t);
      expect(mine, findsOneWidget);
      _forgotten(_note);
      await _login(s, reader);
      final profile = await s.actAs(
        reader,
        GStatementProfileListReq((b) => b.vars.subjectId = seed.helper.userId),
      );
      expect(profile.statementProfileList, hasLength(1));
      expect(profile.statementProfileList.single.revisionId, revision);
      expect(profile.statementProfileList.single.authorId, seed.author.userId);
      await _profile(t, seed);
      expect(find.textContaining(_author, findRichText: true), findsWidgets);
      _forgotten(_note);
      await _login(s, seed.author);
      await goToPath(t, kPathInbox);
      await touch(t, find.text('View response'));
      await pumpUntilVisible(t, find.text(_note));
      expect(find.text('What you wrote'), findsOneWidget);
    },
  );
  _journey(
    'Tab stays in Review; Escape restores the opener or asks to discard, and withdrawal focuses Activity',
    'review-focus',
    (t, s, seed) async {
      await _login(s, seed.helper);
      final revision =
          GetIt.I<StatementSessionCase>().reviews.single.revisionId;
      await _open(t);
      for (final reverse in [false, true]) {
        if (reverse) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        try {
          for (var i = 0; i < 12; i++) {
            await _press(t, LogicalKeyboardKey.tab);
            expect(ownsPrimaryFocus(_sheet), isTrue);
          }
        } finally {
          if (reverse) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        }
      }
      await _press(t, LogicalKeyboardKey.escape);
      expect(_focused(_review), isTrue);
      // Track the actual receipt, so changing the label to a tombstone
      // without removing the row cannot satisfy the withdrawal check.
      final receipt = t
          .element(_review)
          .read<UpdatesFeedCubit>()
          .state
          .items
          .singleWhere((r) => r.statementNotice?.revisionId == revision);
      final reviewRow = find.byKey(ValueKey(receipt.id), skipOffstage: false);
      expect(reviewRow, findsOneWidget);
      expect(_sheet, findsNothing);
      await _decision(s, seed, revision, null);
      await _activate(t, _review);
      await _write(t);
      await _press(t, LogicalKeyboardKey.escape);
      final prompt = find.byType(TenturaConfirmDialog);
      expect(prompt, findsOneWidget);
      await _press(t, LogicalKeyboardKey.escape);
      expect(prompt, findsNothing);
      expect(find.text(_note), findsOneWidget);
      await _decision(s, seed, revision, null);
      await _withdraw(t, s, seed.helper);
      _forgotten(_note);
      _realFocus();
      expect(browserRoute().path, kPathInbox);
      expect(_card, findsNothing);
      expect(reviewRow, findsNothing);
      expect(_review, findsNothing);
      await _switchTabs(t);
      _forgotten(_words);
      _forgotten(_note);
      expect(_card, findsNothing);
      expect(reviewRow, findsNothing);
      expect(_review, findsNothing);
      await touch(t, find.text('Requests').last);
      _forgotten(_words);
      await browserBack(t);
      await pumpSettleBounded(t);
      _forgotten(_words);
      expect(_card, findsNothing);
      expect(reviewRow, findsNothing);
      await goToPath(t, kPathSettings);
      web.window.location.hash = '#$kPathInbox?statementReview=$revision';
      await pumpUntilVisible(
        t,
        find.textContaining(
          RegExp("available|(couldn|can)['’]t (show|open)"),
          findRichText: true,
        ),
      );
      expect(browserRoute().path, kPathInbox);
      expect(_card, findsNothing);
      expect(reviewRow, findsNothing);
      _forgotten(_words);
      // Connection notifications and unrelated contacts may still name Vera.
      expect(find.text(_author, skipOffstage: false), findsNothing);
      expect(_spoken(), isNot(contains('$_author: $_words')));
    },
  );
  _journey(
    'Signing out of an undecided review leaves no note, review or response in another account',
    'draft-switch',
    (t, s, seed) async {
      final other = await s.seed(runId: uniqueRunId('other'));
      await _login(s, seed.helper);
      final revision =
          GetIt.I<StatementSessionCase>().reviews.single.revisionId;
      await _open(t);
      await _write(t);
      await _activate(t, find.text('Approve'));
      expect(_confirm, findsOneWidget);
      await _login(s, other.helper);
      await goToPath(t, kPathInbox);
      await pumpSettleBounded(t);
      _forgotten(_words);
      _forgotten(_note);
      expect(_review, findsNothing);
      expect(_sheet, findsNothing);
      await _login(s, seed.helper);
      await _decision(s, seed, revision, null);
      await _open(t);
      await _activate(t, find.text('Add a note to $_author (optional)'));
      expect(t.widget<EditableText>(_editor).controller.text, isEmpty);
      await _login(s, seed.author);
      await goToPath(t, kPathInbox);
      await pumpSettleBounded(t);
      expect(find.text('View response'), findsNothing);
      _forgotten(_note);
    },
  );
  _journey(
    'Withdrawal removes an open profile statement and attribution immediately',
    'profile-withdraw',
    (t, s, seed) async {
      final reader = await _viewer(s, seed);
      await _login(s, reader);
      await _profile(t, seed);
      await touch(t, _wording);
      await pumpUntilVisible(t, _inside(_sheet, _wording));
      expect(find.textContaining(_author, findRichText: true), findsWidgets);
      // A mutual contact can also appear elsewhere on the profile. Only
      // attribution on the statement list and its detail is withdrawn.
      final statements = find.byWidgetPredicate(
        (w) => w is ProfileStatementsSliver || w is TenturaSheetBody,
        skipOffstage: false,
      );
      expect(
        _inside(statements, find.textContaining(_author, findRichText: true)),
        findsWidgets,
      );
      await _withdraw(t, s, reader, attributionRoot: statements);
    },
    pending: false,
  );
  for (final viaProfile in [false, true]) {
    _field(viaProfile: viaProfile);
    _forward(viaProfile: viaProfile);
  }
}

// A viewer distinct from both parties, with all three pairs mutual.
Future<StatementActor> _viewer(
  StatementBrowserSupport s,
  StatementSeed seed,
) async {
  final reader = (await s.seed(
    runId: uniqueRunId('viewer'),
    helperEmail: seed.helper.email,
  )).author;
  await s.seed(
    runId: uniqueRunId('mutual'),
    authorEmail: seed.author.email,
    helperEmail: reader.email,
  );
  return reader;
}

void _field({required bool viaProfile}) {
  _journey(
    viaProfile
        ? 'Field restores scrolled results, focus and camera after profile Back, and keeps results across Activity'
        : 'Field drops withdrawn wording and attribution while the result is open',
    viaProfile ? 'field-return' : 'field-withdraw',
    (t, s, seed) async {
      final reader = (await s.seed(
        runId: uniqueRunId('reader'),
        helperEmail: seed.helper.email,
      )).author;
      await s.seed(
        runId: uniqueRunId('reader-author'),
        authorEmail: seed.author.email,
        helperEmail: reader.email,
        statements: [
          const SeedStatement(
            by: StatementSeedRole.author,
            about: StatementSeedRole.helper,
            text: 'This helper can organise a workshop.',
            pending: true,
          ),
        ],
      );
      await _login(s, reader);
      if (viaProfile) {
        // Real matches below the person make this list scroll even on desktop.
        for (var i = 0; i < 13; i++) {
          await createPublishedBeacon(title: '$_query repair workshop $i');
        }
      }
      await openConstellation(t);
      await setConstellationViewMode(t, ConstellationViewMode.map);
      if (viaProfile) {
        final graph = readConstellationCubit(t).graphController;
        graph.zoomBy(1.3 / graph.cameraScale);
        await pumpSettleBounded(t);
      }
      await tapConstellationControl(t, _key('constellation.app_bar.search'));
      await pumpUntil(t, browserIsEditing, label: 'focused search');
      final input = _inside(_key(TestIds.constellationFieldSearch), _editor);
      await t.enterText(input, _query);
      final row = find.byKey(
        Key('constellation.field_search.person.${seed.helper.userId}'),
      );
      await pumpUntilVisible(t, row);
      expect(_inside(row, _wording), findsWidgets);
      expect(
        _inside(row, find.textContaining(_author, findRichText: true)),
        findsWidgets,
      );
      if (!viaProfile) {
        await _withdraw(t, s, reader, attributionRoot: row);
        return;
      }
      await _tabTo(t, row);
      ScrollPosition listPosition() => Scrollable.of(t.element(row)).position;
      await pumpUntil(
        t,
        () => listPosition().maxScrollExtent > 0,
        label: 'scrollable workshop results',
      );
      // Leave the selected person's title visible while scrolling the header away.
      await listPosition().moveTo(36);
      await pumpSettleBounded(t);
      final offset = listPosition().pixels;
      expect(offset, greaterThan(0));
      expect(row.hitTestable(), findsOneWidget);
      expect(_focused(row), isTrue);
      // The map body is offstage on compact layouts. Read through the live
      // result each time so a replacement Field cannot hide a camera reset.
      ConstellationCubit field() => t.element(row).read<ConstellationCubit>();
      ({double zoom, Offset centre}) camera() {
        final graph = field().graphController;
        return (
          zoom: graph.cameraScale,
          centre: graph.viewportLocalToScene(
            graph.viewportSize!.center(Offset.zero),
          ),
        );
      }

      final before = camera();
      List<String> rows() {
        // The list virtualizes offscreen rows. Include all loaded pages.
        final hits = field().fieldSearch.results;
        return [
          for (final p in hits.people) 'person.${p.id}',
          for (final r in hits.requests) 'request.${r.id}',
          for (final p in hits.posts) 'post.${p.id}',
        ];
      }

      final loaded = rows();
      expect(loaded, contains('person.${seed.helper.userId}'));
      Object snapshot() => [
        t.widget<EditableText>(input).controller.text,
        rows(),
      ];
      expect(snapshot(), [_query, loaded]);
      await _activate(t, row);
      final preview = _key(TestIds.graphPersonContextPanel);
      await touch(t, _inside(preview, find.byType(TenturaAvatar)).first);
      await pumpUntil(
        t,
        () => browserRoute().path.startsWith(kPathProfileView),
        label: 'profile route',
      );
      await pumpSettleBounded(t);
      await browserBack(t);
      await pumpUntil(
        t,
        () =>
            browserRoute().path == kPathConstellation &&
            (preview.evaluate().isNotEmpty || row.evaluate().isNotEmpty),
        label: 'Back to the Field',
      );
      Future<void> expectRestored() async {
        await pumpUntilVisible(t, row);
        expect(browserRoute().path, kPathConstellation);
        expect(snapshot(), [_query, loaded]);
        await pumpSettleBounded(t);
        expect(_focused(row), isTrue);
        expect(
          listPosition().pixels,
          closeTo(offset, 1),
          reason: 'restored scroll offset',
        );
        final restored = camera();
        expect(
          restored.zoom,
          closeTo(before.zoom, 0.001),
          reason: 'restored zoom',
        );
        expect(
          (restored.centre - before.centre).distance,
          lessThan(1),
          reason: 'restored map centre',
        );
      }

      // Some layouts return directly to results. Check that landing before
      // exercising the explicit return action as well.
      if (preview.evaluate().isEmpty) {
        await expectRestored();
        await _activate(t, row);
      }
      await pumpUntilVisible(t, preview);

      await touch(
        t,
        find
            .byWidgetPredicate(
              (w) => switch (w) {
                Text(:final data) => data == 'Back to results',
                Tooltip(:final message) => message == 'Back to results',
                Icon(:final semanticLabel) =>
                  semanticLabel == 'Back to results',
                _ => false,
              },
            )
            .first,
      );
      await expectRestored();
      await checkResize(
        t,
        surface: 'Field results',
        control: row,
        read: snapshot,
        sizes: boundaryWidths.map((w) => Size(w.toDouble(), 900)),
        settle: () => pumpSettleBounded(t),
      );

      // Switch the mounted Home tabs. openConstellation also sets the map
      // view mode; it is a setup helper, not a way to resume the tab.
      await touch(t, find.text('Activity').hitTestable().last);
      await _activate(t, _review);
      await pumpUntilVisible(t, find.text('Publish this statement?'));
      await _press(t, LogicalKeyboardKey.escape);
      await touch(t, find.text('Field').hitTestable().last);
      await pumpUntilVisible(t, row);
      expect(snapshot(), [_query, loaded]);
      await _withdraw(t, s, reader, attributionRoot: row);
    },
    pending: false,
  );
}

Future<List<Object?>> _edges(
  StatementBrowserSupport s,
  StatementActor sender,
  String id,
) async {
  final data = await s.actAs(
    sender,
    GForwardEdgesFetchReq((b) => b.vars.beaconId = id),
    hasura: true,
  );
  // The trail splits ordinary edges from those whose recipients are hidden.
  // Count both so a block cannot conceal an unintended delivery.
  expect(data.blocked_sent_edges, isEmpty);
  return [
    for (final edge in data.beacon_forward_edge)
      {'recipient_id': edge.recipient.id, 'note': edge.note},
  ];
}

void _forward({required bool viaProfile}) {
  _journey(
    viaProfile
        ? 'Forward keeps the filter, both people and their notes when returning from a profile'
        : 'Forward keeps notes after lost evidence, drops a blocked recipient and requires a new confirmation',
    viaProfile ? 'forward-return' : 'forward-send',
    (t, s, seed) async {
      final sender = await _viewer(s, seed);
      final other = (await s.seed(
        runId: uniqueRunId('recipient'),
        authorEmail: sender.email,
      )).helper;
      await _login(s, sender);
      final request = await createPublishedBeacon(title: _query);
      await goToDeepLink(t, '$kPathForwardBeacon/$request');
      final a = seed.helper.userId;
      final b = other.userId;
      final notes = {
        a: 'Please bring the pump.',
        b: 'Do you have a spare tube?',
      };
      Finder row(String id) => find.byKey(ForwardSendForm.recipientKey(id));
      Future<void> review() async {
        if (_form.evaluate().isEmpty) {
          await touch(t, _key(TestIds.forwardSubmit));
        }
        await pumpUntilVisible(t, row(a));
      }

      for (final id in notes.keys) {
        await touch(t, await revealForwardRecipientCheckbox(t, id));
      }
      await review();
      for (final item in notes.entries) {
        await touch(t, find.byKey(ForwardSendForm.noteButtonKey(item.key)));
        await t.enterText(_inside(row(item.key), _editor), item.value);
        await touch(t, _inside(_form, find.text('Save')));
      }
      Future<void> picker() async {
        if (_inside(
          _form,
          find.byType(TenturaDismissButton),
        ).evaluate().isNotEmpty) {
          await touch(t, _inside(_form, find.byType(TenturaDismissButton)));
        }
      }

      await picker();
      final details = _key(TestIds.forwardRecipientDetails(a));
      await revealForwardRecipientCheckbox(t, a);
      await touch(t, details);
      if (!viaProfile) {
        await pumpUntilVisible(t, _wording);
        expect(find.textContaining(_author, findRichText: true), findsWidgets);
        final card = find.byWidgetPredicate(
          (w) => w is BottomSheet || w is Dialog,
        );
        expect(
          _inside(card, find.textContaining(_author, findRichText: true)),
          findsWidgets,
        );
        await _withdraw(t, s, sender, attributionRoot: card);
        if (card.evaluate().isNotEmpty) {
          await _press(t, LogicalKeyboardKey.escape);
        }
      } else {
        await _press(t, LogicalKeyboardKey.escape);
        final input = _inside(find.byType(TenturaSearchField), _editor);
        await t.enterText(input, 'IT');
        await pumpSettleBounded(t);
        await touch(t, details);
        await touch(t, find.text('View full profile'));
        await pumpUntil(
          t,
          () => browserRoute().path.startsWith(kPathProfileView),
          label: 'recipient profile',
        );
        await pumpSettleBounded(t);
        await browserBack(t);
        await pumpUntil(
          t,
          () =>
              browserRoute().path == '$kPathForwardBeacon/$request' &&
              find.text('View full profile').evaluate().isNotEmpty,
          label: 'Back to the open candidate sheet',
        );
        await touch(
          t,
          _inside(find.byType(TenturaSheetHeader), find.byTooltip('Close')),
        );
        await pumpUntil(
          t,
          () =>
              browserRoute().path.startsWith(kPathForwardBeacon) &&
              details.hitTestable().evaluate().isNotEmpty &&
              ModalRoute.isCurrentOf(t.element(details)) == true,
          label: 'Back to Forward with the same recipient',
        );
        await pumpUntilVisible(t, details);
        expect(t.widget<EditableText>(input).controller.text, 'IT');
      }
      await review();
      for (final item in notes.entries) {
        expect(_inside(row(item.key), find.text(item.value)), findsOneWidget);
      }
      expect(await _edges(s, sender, request), isEmpty);
      if (viaProfile) return;
      final blocked = await s.actAs(
        other,
        GUserBlockReq(
          (b) => b.vars
            ..objectId = sender.userId
            ..cascadeMode = 0,
        ),
        restore: sender,
      );
      expect(blocked.userBlock, isTrue);
      await pumpUntil(
        t,
        () => row(b).evaluate().isEmpty,
        label: 'blocked recipient removed',
      );
      await pumpSettleBounded(t);
      expect(await _edges(s, sender, request), isEmpty);
      await review();
      expect(row(b), findsNothing);
      expect(_inside(row(a), find.text(notes[a]!)), findsOneWidget);
      final send = _key(TestIds.forwardSendFormSubmit);
      expect(_inside(send, find.text('Forward (1)')), findsOneWidget);
      await touch(t, send);
      await pumpUntil(
        t,
        () => row(a).evaluate().isEmpty,
        label: 'confirmed forward completes',
      );
      expect(await _edges(s, sender, request), [
        {'recipient_id': a, 'note': notes[a]},
      ]);
    },
    pending: false,
  );
}
