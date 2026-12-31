import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart' show kPathProfileView;
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_row.dart';
import 'package:tentura/features/inbox/ui/widget/activity_stream_view.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../features/forward/support/forward_screen_wire_harness.dart';
import '../features/forward/support/forward_transparency_harness.dart'
    show forwardRequestId;
import '../support/field_journey.dart';
import '../support/field_search_view.dart';
import '../support/field_search_wire.dart';
import '../support/focus_resize.dart';
import '../support/keyboard_focus.dart';
import '../support/statement_app_harness.dart';
import '../support/statement_copy.dart';
import 'u03_composer_test.dart' show StatementWriter, ComposerKind;
import 'u06_review_test.dart' show ReviewReader;
import 'u07_feedback_test.dart' show FeedbackReader;
import 'u12_recipients_test.dart' show RecipientWire, ForwardJourney;

const _start = Size(599, 900);
final _steps = boundaryWidths.map((width) => Size(width.toDouble(), 900));
const _query = 'fiets';
const _post = 'Ik zoek een fiets voor morgen.';
const _quote = 'Alex repairs bikes at the fiets workshop.';
const _note = 'Thank you for the repair.';
final _row = searchRow(FieldItem.person, alex.id);
final _preview = previewOf(FieldItem.person);
final _back = find.byWidgetPredicate(
  (w) => switch (w) {
    Text(:final data) => data == 'Back to results',
    Tooltip(:final message) => message == 'Back to results',
    Icon(:final semanticLabel) => semanticLabel == 'Back to results',
    _ => false,
  },
);

void _arrange(FieldSearchServer server) {
  final start = _quote.indexOf(_query);
  server
    ..contacts = {alex.id: alex.displayName}
    ..parts = {
      'posts': [fieldPost('P-list', _post)],
    }
    ..answer(
      _query,
      () => searchAnswer(
        people: [
          searchPerson(
            alex,
            quote: searchQuote(maria, _quote, [(start, start + _query.length)]),
          ),
        ],
        posts: [searchPost('P-list', _post)],
      ),
    );
}

void _motion(WidgetTester tester) {
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
}

void main() {
  _probeContract();
  _field();
  _reviews();
  _profile();
  _forward();
  _compact();
}

void _probeContract() {
  for (final scenario in [
    'preserved',
    'bare scope',
    'different control',
    'changed value',
    'layout error',
    'zero width',
    'zero height',
  ]) {
    testWidgets(
      'resize probe reports $scenario and restores its caller’s viewport',
      (t) async {
        final original = t.view.physicalSize;
        final ratio = t.view.devicePixelRatio;
        final first = FocusNode();
        final second = FocusNode();
        addTearDown(first.dispose);
        addTearDown(second.dispose);
        var value = 'kept';
        var visited = false;
        await t.pumpWidget(
          MaterialApp(
            home: LayoutBuilder(
              builder: (context, box) {
                if (box.maxWidth == 599) {
                  visited = true;
                  switch (scenario) {
                    case 'bare scope':
                      first.unfocus();
                    case 'different control':
                      second.requestFocus();
                    case 'changed value':
                      value = 'lost';
                    case 'layout error':
                      FlutterError.reportError(
                        FlutterErrorDetails(
                          exception: FlutterError('fixture layout failed'),
                        ),
                      );
                  }
                }
                return Row(
                  children: [
                    TextButton(
                      focusNode: first,
                      autofocus: true,
                      onPressed: () {},
                      child: const Text('One'),
                    ),
                    TextButton(
                      focusNode: second,
                      onPressed: () {},
                      child: const Text('Two'),
                    ),
                  ],
                );
              },
            ),
          ),
        );
        await t.pump();
        expect(first.hasPrimaryFocus, isTrue);
        final size = switch (scenario) {
          'zero width' => const Size(0, 900),
          'zero height' => const Size(599, 0),
          _ => _start,
        };
        Future<void> probe() => checkResize(
          t,
          surface: 'address book',
          control: find.text('One'),
          read: () => value,
          sizes: [size],
        );
        Object? failure;
        try {
          await probe();
        } on Object catch (error) {
          failure = error;
        }
        if (size.isEmpty) {
          expect(failure, isArgumentError);
        } else if (scenario == 'preserved') {
          expect(failure, isNull);
          expect(visited, isTrue);
          expect(first.hasPrimaryFocus, isTrue);
        } else {
          expect(
            failure.toString(),
            allOf(
              contains('address book'),
              contains('599'),
              contains('900'),
              contains(switch (scenario) {
                'changed value' => 'state',
                'layout error' => 'layout',
                _ => 'focus',
              }),
            ),
          );
        }
        expect(
          t.view.physicalSize,
          original,
          reason: 'restore before returning, not at teardown',
        );
        expect(t.view.devicePixelRatio, ratio);
      },
    );
  }
}

void _field() {
  for (final theme in [ThemeMode.light, ThemeMode.dark]) {
    fieldTest(
      'Dutch results keep their wording, attribution and literal emphasis in $theme beside a non-overlapping preview',
      (f) async {
        await f.search(_query);
        final post = searchRow(FieldItem.post, 'P-list');
        expect(textsWithin(post).join(), contains(_post));
        expect(textsWithin(_row).join(), contains(maria.displayName));
        expect(emphasizedParts(f.tester, _row, _quote), [_query]);
        final emphasis = emphasizedParts(f.tester, post, _post);
        await f.pick(FieldItem.person, alex.id);
        expect(f.showsResults, isTrue);
        expect(f.showsPreview, isTrue);
        for (final result in [_row, post]) {
          expect(result.hitTestable(), findsOneWidget);
          expect(
            f.tester.getRect(result).overlaps(f.tester.getRect(_preview)),
            isFalse,
          );
        }
        expect(emphasis, [_query]);
      },
      arrange: _arrange,
      window: const Size(1280, 900),
      theme: theme,
    );
  }
  for (final empty in [true, false]) {
    fieldTest(
      'the ${empty ? 'empty network invitation' : 'meaning-only suggestion'} survives a change of window class',
      (f) async {
        await f.search(_query);
        final invitation = find.textContaining(
          'No people in your network yet',
          findRichText: true,
        );
        final suggestion = find.textContaining(
          'Try a different phrase or search by name.',
          findRichText: true,
        );
        final message = empty ? invitation : suggestion;
        final other = empty ? suggestion : invitation;
        expect(other, findsNothing);
        final action = empty ? find.text('Invite someone') : _row;
        expect(message, findsOneWidget);
        expect(action, findsOneWidget);
        await f.tabTo(action);
        await checkResize(
          f.tester,
          surface: 'Field suggestion',
          control: action,
          read: () => [
            f.query,
            message.evaluate().length,
            other.evaluate().length,
            searchOutline(),
          ],
          sizes: _steps,
          settle: f.app.settle,
        );
      },
      arrange: (server) {
        server
          ..contacts = empty ? {} : {alex.id: alex.displayName}
          ..answer(
            _query,
            () => empty
                ? searchAnswer(emptyReason: 'noVisiblePeople')
                : searchAnswer(
                    people: [
                      searchPerson(
                        alex,
                        reason: 'semantic',
                        quote: searchQuote(maria, 'Alex repairs bikes.'),
                      ),
                    ],
                  ),
          );
      },
      window: _start,
    );
  }
  for (final preview in [false, true]) {
    fieldTest(
      'one Field pane keeps the ${preview ? 'selected preview' : 'focused result'}, camera and query across both rail boundaries',
      (f) async {
        await f.search(_query);
        await f.tabTo(_row);
        final outline = searchOutline();
        if (preview) {
          await f.pressKey(LogicalKeyboardKey.enter);
          expect(f.showsPreview, isTrue);
          await f.tabTo(_back);
        }
        await checkResize(
          f.tester,
          surface: 'Field',
          control: preview ? _back : _row,
          sizes: _steps,
          settle: f.app.settle,
          read: () => [
            f.camera.zoom,
            _writes(f.app),
            if (preview)
              textsWithin(_preview)
            else ...[
              f.query,
              searchOutline(),
            ],
          ],
          layout: (size) {
            expect(
              find.byType(NavigationRail),
              size.width >= 600 ? findsOneWidget : findsNothing,
            );
            final panes = [
              find.byKey(TestIds.key(TestIds.constellationFieldSearch)),
              for (final item in FieldItem.values) previewOf(item),
            ].expand((pane) => pane.evaluate());
            expect(panes, hasLength(1), reason: 'One Field pane at $size');
            expect(f.showsResults, !preview);
            expect(f.showsPreview, preview);
          },
        );
        if (preview) await f.press('Back to results');
        expect(f.query, _query);
        expect(searchOutline(), outline);
        expect(f.hasFocus(_row), isTrue);
      },
      arrange: _arrange,
      window: _start,
    );
  }
  fieldTest(
    'a scrolled person restores camera, offset, focus and loaded rows after profile, preview and resize',
    (f) async {
      await f.search(_query);
      final row = searchRow(FieldItem.person, alex.id);
      await f.bring(row);
      await Scrollable.ensureVisible(f.tester.element(row), alignment: 0.5);
      await f.app.settle();
      await f.tabTo(row);
      final position = Scrollable.of(f.tester.element(row)).position;
      final pixels = position.pixels;
      expect(pixels, greaterThan(0));
      final rows = searchOutline();
      final camera = f.camera;
      await f.pressKey(LogicalKeyboardKey.enter);
      final avatar = find
          .descendant(of: _preview, matching: find.byType(TenturaAvatar))
          .first;
      await f.tester.ensureVisible(avatar);
      await f.tester.tap(avatar);
      await f.app.settle();
      expect(f.app.address, startsWith('$kPathProfileView/${alex.id}'));
      await f.app.goBack();
      await f.app.settle();
      await f.resize(const Size(600, 900));
      await f.resize(_start);
      if (f.showsPreview) await f.press('Back to results');
      expect(f.query, _query);
      expect(f.hasFocus(row), isTrue);
      expect(searchOutline(), rows);
      expect(
        Scrollable.of(f.tester.element(row)).position.pixels,
        closeTo(pixels, 1),
      );
      f.expectCamera(camera);
    },
    arrange: (server) {
      final people = [
        for (var i = 0; i < 18; i++)
          i == 12
              ? alex
              : Profile(
                  id: 'U${(i + 1).toString().padLeft(12, '0')}',
                  displayName: 'Workshop $i',
                ),
      ];
      server
        ..contacts = {for (final p in people) p.id: p.displayName}
        ..answer(
          _query,
          () => searchAnswer(
            people: [for (final p in people) searchPerson(p)],
          ),
        );
    },
    window: _start,
  );
  for (final returning in [false, true]) {
    fieldTest(
      'reduced motion ${returning ? 'returns to a focused row' : 'opens the selected preview'} in one frame',
      (f) async {
        await f.search(_query);
        await f.tabTo(_row);
        Future<void> prepare() async {
          expect(f.hasFocus(_row), isTrue);
          if (returning) {
            await f.pressKey(LogicalKeyboardKey.enter);
            await f.tabTo(_back);
          }
        }

        Object outcome() {
          expect(f.showsPreview, !returning, reason: 'preview visible');
          expect(f.showsResults, returning, reason: 'results visible');
          // Check primary focus, not the semantics isFocused flag: that
          // flag may be published a frame after the focus actually moves.
          final selected = f.cubit.state.selectedPersonId;
          if (returning) {
            expect(f.hasFocus(_row), isTrue);
            return (selected, alex.id);
          }
          if (f.hasFocus(_back)) return (selected, 'Back to results');
          final focus = FocusManager.instance.primaryFocus;
          if (focus == null || focus is FocusScopeNode) return (selected, null);
          final control = f.tester
              .getSemantics(
                find.byElementPredicate((e) => identical(e, focus.context)),
              )
              .getSemanticsData();
          expect(
            control.hasAction(SemanticsAction.tap),
            isTrue,
            reason: 'Focus must land on a control, not the preview container',
          );
          return (selected, control.label, control.tooltip);
        }

        // Record the settled destination before repeating the same keystroke
        // without animations. Focus node IDs may change on a rebuild.
        await prepare();
        await f.pressKey(LogicalKeyboardKey.enter);
        final normal = outcome();
        expect(f.cubit.state.selectedPersonId, returning ? isNull : alex.id);
        if (!returning) {
          await f.tabTo(_back);
          await f.pressKey(LogicalKeyboardKey.enter);
        }
        _motion(f.tester);
        await f.app.settle();
        await prepare();
        await f.tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await f.tester.pump();
        expect(outcome(), normal, reason: 'Same selection and focused control');
        _realFocus();
      },
      arrange: _arrange,
      window: _start,
    );
  }
}

List<String> _writes(StatementApp app) => [
  for (final call in app.peer.calls)
    if (RegExp(r'\bmutation\b').hasMatch(call.body)) call.field,
];

void _reviews() {
  for (final width in [599, 600]) {
    statementTest(
      'Activity opened at $width keeps the note editor and closes its entire revoked stack without deciding',
      (t, app) async {
        t.view.physicalSize = Size(width.toDouble(), 900);
        final reader = ReviewReader(t, app);
        await reader.openReview();
        expect(
          find.byType(width == 599 ? BottomSheet : Dialog),
          findsOneWidget,
        );
        await reader.openEditor();
        await reader.type(_note);
        await checkResize(
          t,
          surface: 'Activity note',
          control: reader.field,
          read: () => [reader.draft, reader.decisions],
          sizes: _steps,
          settle: app.settle,
        );
        await reader.press(reader.label(RegExp(r'^Done$')));
        if (width == 599) {
          await reader.press(reader.label(RegExp(r'^Approve$')));
          expect(
            reader.label(RegExp(r'^Approve and send note$')),
            findsOneWidget,
          );
        } else {
          await reader.key(LogicalKeyboardKey.escape);
          expect(reader.prompt, findsOneWidget);
        }
        await _loseAccess(reader);
      },
    );
  }
  statementTest(
    'a revoked note editor leaves another real Activity control focused and no draft in the next review',
    (t, app) async {
      t.view.physicalSize = smallPhone;
      final reader = ReviewReader(t, app);
      await reader.openReview();
      await reader.writeNote(_note);
      await reader.openEditor(note: _note);
      await _loseAccess(reader);
    },
  );
  statementTest(
    'reduced motion removes a withdrawn card with a real fallback focus in the first frame after the updated list arrives',
    (t, app) async {
      _motion(t);
      final reader = ReviewReader(t, app);
      await reader.openActivity();
      Focus.of(t.element(reader.reviewAction)).requestFocus();
      await t.pump();
      expect(labelHasPrimaryFocus(reader.reviewAction), isTrue);
      reader.server.withdrawn = true;
      // Count frames from the response, not from the start of network I/O.
      final activity = t.widget<ActivityStreamView>(
        find.byType(ActivityStreamView),
      );
      await app.valueOf(() async {
        await activity.statements!.refresh();
        return null;
      });
      await t.pump();
      reader.expectActivity(card: false);
      _realFocus();
    },
  );
}

void _realFocus() {
  final focus = FocusManager.instance.primaryFocus;
  expect(focus, isNotNull);
  expect(focus, isNot(isA<FocusScopeNode>()));
  expect(focus!.context, isNotNull);
  expect(ModalRoute.of(focus.context!)?.isCurrent, isTrue);
}

Future<void> _loseAccess(ReviewReader reader) async {
  reader.server.visible = false;
  await reader.invalidate();
  expect(_writes(reader.app), isNot(contains('statementDecide')));
  reader.expectActivity(card: false);
  reader.expectNowhere([_note]);
  _realFocus();
  reader.server
    ..revise()
    ..visible = true;
  await reader.invalidate();
  await reader.enterReview();
  await reader.untilReview();
  await reader.openEditor();
  expect(reader.draft, isEmpty);
  expect(reader.decisions, isEmpty);
}

void _profile() {
  statementTest(
    'a scrolled profile keeps its open detail, focus and position through both boundaries',
    (t, app) async {
      t.view.physicalSize = _start;
      final rows = [
        for (var i = 1; i <= 8; i++)
          profileRow('$i', author: maria, text: '$_quote $i'),
      ];
      servePublished(app.peer, () => rows, notFound: const PeerRejection(1002));
      await app.openProfile();
      final text = findWords('$_quote 8');
      await t.ensureVisible(text);
      await app.settle();
      final position = Scrollable.of(t.element(text)).position;
      expect(position.pixels, greaterThan(0));
      final offset = position.pixels;
      final writes = _writes(app);
      await t.tap(text);
      await app.settle();
      final action = onTopRoute(findWords('Report'));
      expect(action, findsOneWidget);
      Focus.of(t.element(action)).requestFocus();
      await t.pump();
      await checkResize(
        t,
        surface: 'Profile detail',
        control: action,
        sizes: _steps,
        settle: app.settle,
        read: () => [
          Scrollable.of(t.element(text.first)).position.pixels,
          onTopRoute(text).evaluate().length,
          _writes(app),
        ],
      );
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      expect(_writes(app), writes);
      expect(text, findsOneWidget);
      expect(
        Scrollable.of(t.element(text)).position.pixels,
        closeTo(offset, 1),
      );
    },
  );
}

void _forward() {
  const id = 'Ualex00000001';
  testWidgets(
    'Forward keeps the selection, notes and filter across resize and sends exactly the reconfirmed audience',
    (t) async {
      final wire = RecipientWire()..evidence = true;
      await wire.open(t, () async {
        await wire.prepareNotes(t);
        final send = find.byKey(TestIds.key(TestIds.forwardSendFormSubmit));
        Focus.of(
          t.element(find.descendant(of: send, matching: find.byType(Text))),
        ).requestFocus();
        await t.pump();
        expect(ownsPrimaryFocus(send), isTrue);
        await checkResize(
          t,
          surface: 'Forward notes',
          control: send,
          sizes: _steps,
          settle: () async {
            await t.pumpAndSettle();
          },
          read: () => [
            {...wire.cubit.state.selectedIds},
            {...wire.cubit.state.perRecipientNotes},
            find.text('Bring a wrench').evaluate().length,
            find.text('Meet at the bridge').evaluate().length,
            wire.sentNamed('ForwardBeacon').length,
          ],
        );
        expect(wire.sentNamed('ForwardBeacon'), isEmpty);
        await t.tap(find.byType(TenturaDismissButton));
        await t.pumpAndSettle();
        final filter = find.byType(EditableText).first;
        await t.enterText(filter, 'Alex');
        await t.pumpAndSettle();
        await checkResize(
          t,
          surface: 'Forward filter',
          control: filter,
          sizes: _steps,
          settle: () async {
            await t.pumpAndSettle();
          },
          read: () => [
            t.widget<EditableText>(filter).controller.text,
            wire.sentNamed('ForwardBeacon').length,
            {...wire.cubit.state.selectedIds},
            {...wire.cubit.state.perRecipientNotes},
          ],
        );
        expect(wire.sentNamed('ForwardBeacon'), isEmpty);
        await t.tap(find.byKey(TestIds.key(TestIds.forwardSubmit)));
        await t.pumpAndSettle();
        wire
          ..evidence = false
          ..refresh(RealtimeEntityKind.profile);
        await t.pumpAndSettle();
        expect(find.text('Bring a wrench'), findsOneWidget);
        expect(find.text('Meet at the bridge'), findsOneWidget);
        await wire.sendRemaining(t);
        wire.expectSingleForward(
          requestId: forwardRequestId,
          recipientId: id,
          personalNote: 'Bring a wrench',
        );
      }, size: _start);
    },
  );
  testWidgets(
    'reduced motion selects a focused Forward recipient within one frame',
    (t) async {
      _motion(t);
      final wire = RecipientWire();
      await wire.open(t, () async {
        final check = forwardCheckbox(id);
        await revealInForwardList(t, check);
        for (var i = 0; i < 40 && !ownsPrimaryFocus(check); i++) {
          await t.sendKeyEvent(LogicalKeyboardKey.tab);
          await t.pumpAndSettle();
        }
        expect(ownsPrimaryFocus(check), isTrue);
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.pump();
        wire.unsent({id});
        expect(t.widget<ForwardRowCheckbox>(check).value, isTrue);
        expect(ownsPrimaryFocus(check) || labelHasPrimaryFocus(check), isTrue);
      });
    },
  );
}

void _phone(WidgetTester t, double scale) {
  t.view.physicalSize = smallPhone;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> _reach(WidgetTester t, Finder label) async {
  expect(label, findsOneWidget);
  await Scrollable.ensureVisible(t.element(label), alignment: 0.5);
  await t.pump();
  expect(label.hitTestable(), findsOneWidget);
  expect(
    t.getRect(label).bottom,
    lessThanOrEqualTo(smallPhone.height - t.view.viewInsets.bottom),
    reason: label.toString(),
  );
  // Check all exposed tap actions, not just the named travel stops. The
  // guideline skips targets clipped at scroll boundaries, so also check
  // each named target explicitly once scrolled into view.
  await expectLater(t, meetsGuideline(androidTapTargetGuideline));
  final target = t.getSemantics(label).rect.size;
  expect(
    target.shortestSide,
    greaterThanOrEqualTo(48),
    reason: '$label has target $target',
  );
  expect(t.takeException(), isNull);
}

void _compact() {
  for (final locale in [const Locale('en'), const Locale('ru')]) {
    for (final scale in [1.0, 2.0]) {
      final mode = '$locale at ${scale * 100}%';
      statementTest(
        '375×667 $mode review decisions and note actions are reachable above the keyboard',
        (t, app) async {
          final reader = ReviewReader(t, app, locale: locale);
          await reader.openReview();
          _phone(t, scale);
          await app.settle();
          final approve = reader.label(RegExp(r'^Approve$'));
          final decline = reader.label(RegExp(r'^Decline$'));
          if (scale == 2) {
            final a = t.getRect(approve);
            final b = t.getRect(decline);
            expect(
              a.bottom <= b.top || b.bottom <= a.top,
              isTrue,
              reason: 'Stack the decisions',
            );
          }
          for (final action in [
            reader.closeControl,
            approve,
            decline,
            reader.label(RegExp(r'^Report statement$')),
            reader.label(RegExp(r'^Add a note to \{\w+\} \(optional\)$')),
          ]) {
            await _reach(t, action);
          }
          await reader.openEditor();
          await expectLater(t, meetsGuideline(androidTapTargetGuideline));
          await reader.type(_note);
          t.view.viewInsets = const FakeViewPadding(bottom: 300);
          addTearDown(t.view.resetViewInsets);
          await app.settle();
          await expectLater(t, meetsGuideline(androidTapTargetGuideline));
          await _reach(t, reader.field);
          await _reach(t, reader.label(RegExp(r'^Cancel$')));
          final done = reader.label(RegExp(r'^Done$'));
          await _reach(t, done);
          await reader.press(done);
          reader.expectReview(note: _note);
          await expectLater(t, meetsGuideline(androidTapTargetGuideline));
          expect(reader.decisions, isEmpty);
        },
      );
      for (final empty in [true, false]) {
        statementTest(
          '375×667 $mode ${empty ? 'empty shared picker' : 'shared Request and revoked link'} keeps text and reachable actions',
          (t, app) async {
            const title = 'Repair workshop';
            final writer = StatementWriter(
              t,
              app,
              ComposerKind.named,
              locale: locale,
            );
            await writer.openProfile(
              requests: [if (!empty) (id: 'Brequest00001', title: title)],
            );
            await writer.openComposer();
            await writer.type(_note);
            _phone(t, scale);
            await app.settle();
            await _reach(t, writer.label(RegExp(r'^Related Requests$')));
            await writer.openPicker();
            await expectLater(t, meetsGuideline(androidTapTargetGuideline));
            await _reach(t, onTopRoute(find.byType(TenturaDismissButton)));
            final skip = writer.label(RegExp(r'^Continue without a link$'));
            await _reach(t, skip);
            if (empty) {
              expect(
                writer.texts.join(),
                contains(
                  lookupL10n(
                    locale,
                  ).statementRequestPickerEmpty(alex.displayName),
                ),
              );
              await writer.press(skip);
            } else {
              final request = onTopRoute(findWords(title));
              await _reach(t, request);
              await writer.press(request);
              expect(onTopRoute(findWords(title)), findsOneWidget);
              await _reach(
                t,
                writer.label(
                  RegExp(
                    r'^Remove( the| this)?( link| request)?$',
                    caseSensitive: false,
                  ),
                ),
              );
              app.peer.answers['statementSubmit'] = (_) =>
                  throw const PeerRejection(1001);
              await _reach(t, writer.send);
              await writer.press(writer.send);
              expect(writer.written('requestId'), ['Brequest00001']);
              expect(onTopRoute(findWords(title)), findsNothing);
              expect(
                findWords(lookupL10n(locale).statementComposerLinkRefused),
                findsWidgets,
              );
            }
            expect(writer.draft, _note);
            await _reach(t, writer.send);
          },
        );
      }
      statementTest(
        '375×667 $mode feedback Later, Undo and Dismiss remain reachable and at least 48 dp',
        (t, app) async {
          final reader = FeedbackReader(t, app, locale: locale);
          await reader.openWith([alex]);
          _phone(t, scale);
          await app.settle();
          final give = reader.onPage(RegExp(r'^Give feedback$'));
          final scroll = find
              .descendant(
                of: find.byType(ActivityStreamView),
                matching: find.byType(CustomScrollView),
              )
              .first;
          for (var step = 0; step < 12 && give.evaluate().isEmpty; step++) {
            await t.drag(scroll, const Offset(0, -210));
            await app.settle();
          }
          await _reach(t, give);
          for (final action in ['Later', 'Dismiss']) {
            final button = reader.onPage(RegExp('^$action\$'));
            await _reach(t, button);
            await reader.press(button);
            reader.expectNoCard();
            final undo = reader.anywhere(RegExp(r'^Undo$'));
            await _reach(t, undo);
            await reader.press(undo);
            reader.expectCard();
          }
        },
      );
    }
  }
}
