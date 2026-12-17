// A20: author screen «Подвести итоги». Pumps `ClosureAuthorView` (body of the
// screen, no AutoRouter) under a real `ClosureAuthorCubit` over a real
// `ClosureCase` on a fake `ClosureRepository`. Contract the implementation must
// follow:
//  - cubit: `ClosureAuthorCubit(ClosureCase, {required String beaconId})`,
//    loads `fetchState` on creation, every write passes `expectedEpoch`;
//    `ClosureStaleEpochException` => `fetchState` again + a SnackBar.
//  - `ClosureState.extensionsUsed` (int, default 0; server `extensions_used`).
//  - Controls are found by visible text and semantics labels: each outcome
//    option and the bookmark toggle expose a label with the member's name
//    (bookmark label contains «закладк»); sliders appear in row order.
//  - Only these ValueKeys are pinned (no visible text exists for them):
//    `closure.author.preview.<id>` (the bar itself; its width is proportional
//    to the member's silent share), `closure.author.split.save`,
//    `closure.author.story.save`.
//  - strings are Russian (locale `ru`), keys `closureAuthor*` in both ARBs.

import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/closure/domain/closure_exception.dart';
import 'package:tentura/features/closure/domain/entity/closure_member.dart';
import 'package:tentura/features/closure/domain/entity/closure_outcome.dart';
import 'package:tentura/features/closure/domain/entity/closure_role.dart';
import 'package:tentura/features/closure/domain/silent_preview.dart';
import 'package:tentura/features/closure/domain/entity/closure_state.dart';
import 'package:tentura/features/closure/domain/use_case/closure_case.dart';
import 'package:tentura/features/closure/ui/bloc/closure_author_cubit.dart';
import 'package:tentura/features/closure/ui/screen/closure_author_screen.dart';
import 'package:tentura/features/closure/ui/widget/closure_footer.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart' as dates;
import '../../support/people_tags_widget_harness.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/transparency_hint_expectations.dart';
import 'support/closure_transparency_harness.dart';

const _beaconId = 'Bclosure00001';
const _epoch = 4;

final class _FakeClosureRepository implements ClosureRepository {
  _FakeClosureRepository(this.state, {this.persistOutcomes = false});

  final bool persistOutcomes;

  ClosureState state;
  int fetchCount = 0;
  Object? throwOnWrite;
  final calls = <String, Map<String, Object?>>{};

  Future<void> _write(String name, Map<String, Object?> args) async {
    calls[name] = args;
    final e = throwOnWrite;
    // ignore: only_throw_errors
    if (e != null) throw e;
  }

  @override
  Future<ClosureState> fetchState(String beaconId) async {
    fetchCount++;
    return state;
  }

  @override
  Future<void> saveOutcome({
    required String beaconId,
    required int expectedEpoch,
    required String helperId,
    required ClosureOutcome? outcome,
  }) async {
    await _write('saveOutcome', {
      'expectedEpoch': expectedEpoch,
      'helperId': helperId,
      'outcome': outcome,
    });
    if (persistOutcomes) {
      final outcomes = {...?state.outcomes};
      if (outcome == null) {
        outcomes.remove(helperId);
      } else {
        outcomes[helperId] = outcome;
      }
      state = state.copyWith(outcomes: outcomes);
    }
  }

  @override
  Future<void> saveAuthorSplit({
    required String beaconId,
    required int expectedEpoch,
    required Map<String, int>? split,
  }) => _write('saveAuthorSplit', {
    'expectedEpoch': expectedEpoch,
    'split': split,
  });

  @override
  Future<void> setMark({
    required String beaconId,
    required int expectedEpoch,
    required String targetId,
    required bool on,
  }) => _write('setMark', {
    'expectedEpoch': expectedEpoch,
    'targetId': targetId,
    'on': on,
  });

  @override
  Future<void> saveStory({
    required String beaconId,
    required int expectedEpoch,
    required String body,
  }) => _write('saveStory', {'expectedEpoch': expectedEpoch, 'body': body});

  @override
  Future<void> closeNow({
    required String beaconId,
    required int expectedEpoch,
  }) => _write('closeNow', {'expectedEpoch': expectedEpoch});

  @override
  Future<void> extendClosure({
    required String beaconId,
    required int expectedEpoch,
  }) => _write('extendClosure', {'expectedEpoch': expectedEpoch});

  @override
  Future<void> reopen({
    required String beaconId,
    required int expectedEpoch,
  }) => _write('reopen', {'expectedEpoch': expectedEpoch});

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ClosureMember _member(String id, {String? name, String? departure}) =>
    ClosureMember(
      id: id,
      displayName: name ?? 'Name $id',
      departure: departure,
    );

ClosureState _state({
  List<ClosureMember>? members,
  Map<String, ClosureOutcome>? outcomes,
  Map<String, int>? split,
  List<String> myMarks = const [],
  String? story,
  bool canCloseNow = false,
  bool canReopen = false,
  DateTime? earlyCloseAt,
  int extensionsUsed = 0,
}) => ClosureState(
  epoch: _epoch,
  status: 1,
  role: ClosureRole.author,
  members:
      members ?? [_member('u1'), _member('u2'), _member('u3'), _member('u4')],
  closesAt: DateTime.utc(2030, 1, 10, 12),
  outcomes: outcomes ?? const {},
  split: split,
  myMarks: myMarks,
  story: story,
  canCloseNow: canCloseNow,
  canReopen: canReopen,
  earlyCloseAt: earlyCloseAt,
  extensionsUsed: extensionsUsed,
);

Key _k(String s) => ValueKey<String>(s);

Finder _outcome(String id, String label) =>
    find.bySemanticsLabel(RegExp('Name $id\\b.*$label')).first;

Finder _mark(String id) =>
    find.bySemanticsLabel(RegExp('Name $id\\b.*закладк')).first;

Finder _name(String id) => find.text('Name $id');

Future<_FakeClosureRepository> _pump(
  WidgetTester tester,
  ClosureState state, {
  Size size = const Size(360, 2400),
  Locale locale = const Locale('ru'),
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final fake = _FakeClosureRepository(state);
  final cubit = ClosureAuthorCubit(
    ClosureCase(fake),
    beaconId: _beaconId,
  );
  addTearDown(cubit.close);
  await tester.pumpPeopleTagsWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(
        body: BlocProvider<ClosureAuthorCubit>.value(
          value: cubit,
          child: const ClosureAuthorView(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return fake;
}

ButtonStyleButton _button(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ),
    );

final _standalone20 = RegExp(r'(?<!\d)20(?!\d)');

final _allDone = {
  for (final id in ['u1', 'u2', 'u3']) id: ClosureOutcome.done,
};

double _barWidth(WidgetTester tester, String id) {
  final f = find.byKey(_k('closure.author.preview.$id'));
  return f.evaluate().isEmpty ? 0 : tester.getSize(f).width;
}

/// Fixed silent shares (server vectors) -> bar widths proportional to them.
void _expectRatios(WidgetTester tester, List<double> shares) {
  final w = [
    for (var i = 1; i <= shares.length; i++) _barWidth(tester, 'u$i'),
  ];
  expect(w[0], greaterThan(0));
  for (var i = 1; i < shares.length; i++) {
    expect(
      w[i] / w[0],
      closeTo(shares[i] / shares[0], 0.02),
      reason: 'u${i + 1}',
    );
  }
}

bool _focusMatches(Finder f) {
  final c = FocusManager.instance.primaryFocus?.context;
  if (c == null) return false;
  for (final e in f.evaluate()) {
    if (identical(e, c)) return true;
    var hit = false;
    c.visitAncestorElements((a) {
      if (identical(a, e)) hit = true;
      return !hit;
    });
    if (hit) return true;
    e.visitAncestorElements((a) {
      if (identical(a, c)) hit = true;
      return !hit;
    });
    if (hit) return true;
  }
  return false;
}

/// Tabs through [groups]; any order inside a group, strict between groups.
Future<void> _expectFocusGroups(
  WidgetTester tester,
  List<List<Finder>> groups,
) async {
  var guard = 0;
  while (!groups.first.any(_focusMatches) && guard++ < 12) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  var firstStop = true;
  for (var g = 0; g < groups.length; g++) {
    final remaining = [...groups[g]];
    while (remaining.isNotEmpty) {
      if (!firstStop) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      firstStop = false;
      final hit = remaining.indexWhere(_focusMatches);
      expect(hit, isNonNegative, reason: 'group $g: focus not in $remaining');
      remaining.removeAt(hit);
    }
  }
}

Future<void> _finishNonReopenableCheck(WidgetTester tester) async {
  await tester.tap(find.text('Завершить сейчас'));
  await tester.pumpAndSettle();
  final dialog = find.byType(AlertDialog);
  expect(dialog, findsOneWidget);
  await tester.tap(
    find.descendant(
      of: dialog,
      matching: find.widgetWithText(FilledButton, 'Завершить сейчас'),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('Outcome visibility disclosure', () {
    Future<_FakeClosureRepository> openReview(
      WidgetTester tester, {
      _FakeClosureRepository? repository,
      Locale locale = const Locale('en'),
      NavigatorObserver? observer,
    }) async {
      final fake =
          repository ??
          _FakeClosureRepository(
            _state(members: [_member('u1')]).copyWith(status: 0),
            persistOutcomes: true,
          );
      final cubit = ClosureAuthorCubit(
        ClosureCase(fake),
        beaconId: closureRequestId,
      );
      addTearDown(cubit.close);
      await pumpClosureTransparencyPage(
        tester,
        cubit,
        locale: locale,
        observer: observer,
      );
      expect(_name('u1'), findsOneWidget);
      return fake;
    }

    Future<void> choose(WidgetTester tester, String label) async {
      final option = find.text(label);
      expect(option, findsOneWidget);
      await tester.ensureVisible(option);
      await tester.pumpAndSettle();
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(option).flagsCollection.isSelected,
        Tristate.isTrue,
      );
    }

    void expectNoAttributionChoice() {
      for (final copy in confirmationAttributionOptions) {
        expect(find.text(copy), findsNothing);
      }
    }

    testWidgets('confirmation attribution is absent with no helpers', (
      tester,
    ) async {
      await _pump(
        tester,
        _state(members: []),
        locale: const Locale('en'),
      );
      expect(find.byType(ClosureAuthorView), findsOneWidget);
      expect(find.text('Done'), findsNothing);
      expectNoAttributionChoice();
    });

    testWidgets(
      'confirmation attribution appears beside the notice after marking a helper Done',
      (tester) async {
        final repository = await openReview(tester);
        expect(repository.state.outcomes, isEmpty);
        expectNoAttributionChoice();

        for (final label in ['Not done', "Can't judge"]) {
          await choose(tester, label);
          expectNoAttributionChoice();
        }

        await choose(tester, 'Done');
        final hint = find.text(confirmationVisibilityCopy);
        expect(hint, findsOneWidget);
        // The confirmation controls belong to the review body with the
        // disclosure, not to a separate dialog or sheet.
        final section = find.ancestor(
          of: hint,
          matching: find.byType(ListView),
        );
        expect(section, findsOneWidget);
        for (final copy in confirmationAttributionOptions) {
          final option = find.text(copy);
          expect(option, findsOneWidget);
          expect(
            find.descendant(of: section, matching: option),
            findsOneWidget,
          );
        }
      },
    );

    testWidgets(
      'confirmation attribution options use interactive design-system controls',
      (tester) async {
        await openReview(tester);
        await choose(tester, 'Done');
        final options = confirmationAttributionOptions.map(find.text).toList();
        for (final option in options) {
          expect(option, findsOneWidget);
        }

        // The existing filter row is also a single-choice control. Accept it
        // or two interactive TenturaListRows, but not raw widgets merely
        // placed inside a design-system card.
        final filterRow = find.byKey(TenturaFilterChipRow.scrollKey);
        if (filterRow.evaluate().isNotEmpty) {
          expect(filterRow, findsOneWidget);
          final chips = find.descendant(
            of: filterRow,
            matching: find.byType(FilterChip),
          );
          expect(chips, findsNWidgets(2));
          for (final option in options) {
            expect(
              find.descendant(of: chips, matching: option),
              findsOneWidget,
            );
          }
        } else {
          final usedRows = <Element>{};
          for (final option in options) {
            final row = find.ancestor(
              of: option,
              matching: find.byWidgetPredicate(
                (widget) => widget is TenturaListRow && widget.onTap != null,
              ),
            );
            expect(row, findsOneWidget);
            usedRows.add(tester.element(row));
          }
          expect(usedRows, hasLength(2));
        }
      },
    );

    testWidgets(
      'confirmation attribution disappears when the last Done helper is marked Not done',
      (
        tester,
      ) async {
        await openReview(tester);
        await choose(tester, 'Done');
        for (final copy in confirmationAttributionOptions) {
          expect(find.text(copy), findsOneWidget);
        }
        await choose(tester, 'Not done');
        expectNoAttributionChoice();
        expect(find.text(confirmationVisibilityCopy), findsOneWidget);
      },
    );

    testWidgets('confirmation attribution is shared by all Done helpers', (
      tester,
    ) async {
      await _pump(
        tester,
        _state(
          members: [_member('u1'), _member('u2')],
          outcomes: {'u1': ClosureOutcome.done, 'u2': ClosureOutcome.done},
        ),
        locale: const Locale('en'),
      );
      for (final id in ['u1', 'u2']) {
        expectClosureOptionSelected(
          tester,
          _outcome(id, 'Done'),
          selected: true,
        );
      }
      for (final copy in confirmationAttributionOptions) {
        expect(find.text(copy), findsOneWidget);
      }
    });

    testWidgets(
      'confirmation attribution defaults to showing the author’s name',
      (
        tester,
      ) async {
        await openReview(tester);
        await choose(tester, 'Done');
        expectClosureOptionSelected(
          tester,
          find.text(showMyNameCopy),
          selected: true,
        );
        expectClosureOptionSelected(
          tester,
          find.text(anonymousCopy),
          selected: false,
        );
      },
    );

    testWidgets('confirmation attribution uses Russian labels at phone width', (
      tester,
    ) async {
      useDisclosurePhoneSurface(tester);
      await openReview(tester, locale: const Locale('ru'));
      await choose(tester, 'Выполнено');
      final russian = confirmationAttributionOptions
          .map(russianConfirmationAttributionCopy)
          .toList();
      expect(russian.toSet(), hasLength(2));
      for (final copy in russian) {
        expect(find.text(copy), findsOneWidget);
      }
      expectNoAttributionChoice();
      expect(tester.takeException(), isNull);
    });

    for (final (language, surface, anonymousNoticeCopy) in const [
      ('en', 'English desktop', anonymousConfirmationVisibilityCopy),
      ('ru', 'Russian phone', anonymousConfirmationVisibilityCopyRu),
    ]) {
      testWidgets(
        'confirmation disclosure follows the selected attribution on $surface',
        (tester) async {
          final russian = language == 'ru';
          if (russian) {
            useDisclosurePhoneSurface(tester);
          } else {
            tester.view
              ..devicePixelRatio = 1
              ..physicalSize = const Size(1440, 900);
            addTearDown(tester.view.reset);
          }
          const responses = {
            'ClosureState': {
              '__typename': 'query_root',
              'closureState': {
                '__typename': 'ClosureState',
                'epoch': _epoch,
                'status': 0,
                'role': 'author',
                'members': [
                  {
                    '__typename': 'ClosureMember',
                    'id': 'Uhelper000001',
                    'displayName': 'Ada',
                    'notInRequest': false,
                  },
                ],
                'outcomes': [
                  {
                    '__typename': 'ClosureOutcomeEntry',
                    'helperId': 'Uhelper000001',
                    'outcome': 'done',
                  },
                ],
                'myMarks': <String>[],
                'closesAt': '2030-01-10T12:00:00Z',
                'canCloseNow': true,
                'canReopen': true,
                'extensionsUsed': 0,
              },
            },
          };
          await withRemoteWire(responses, <WireSent>[], (remote) async {
            final cubit = ClosureAuthorCubit(
              ClosureCase(ClosureRepository(remote)),
              beaconId: closureRequestId,
            );
            addTearDown(cubit.close);
            await pumpClosureTransparencyPage(
              tester,
              cubit,
              locale: Locale(language),
            );

            String localizedOption(String english) =>
                russian ? russianConfirmationAttributionCopy(english) : english;
            final named = find.text(
              russian
                  ? expectRussianVisibilityDisclosure(
                      confirmationVisibilityCopy,
                    )
                  : confirmationVisibilityCopy,
            );
            final link = find.text(
              russian ? visibilityLinkRu : visibilityLinkEn,
            );
            final anonymous = find.descendant(
              of: find.ancestor(of: link, matching: find.byType(TenturaNotice)),
              matching: find.text(anonymousNoticeCopy),
            );
            expect(named, findsOneWidget);
            expect(anonymous, findsNothing);

            await choose(tester, localizedOption(anonymousCopy));
            expect(
              named,
              findsNothing,
              reason: 'Anonymous must not promise a by-name confirmation',
            );
            expect(link, findsOneWidget);
            expect(anonymous, findsOneWidget);
            await tester.ensureVisible(anonymous);
            await tester.pumpAndSettle();
            expect(
              tester.renderObject<RenderParagraph>(anonymous).didExceedMaxLines,
              isFalse,
            );
            expect(tester.takeException(), isNull);

            await choose(tester, localizedOption(showMyNameCopy));
            expect(named, findsOneWidget);
            expect(anonymous, findsNothing);
          });
        },
      );
    }

    for (final (label, outcome) in [
      ('unset', null),
      ('Done', ClosureOutcome.done),
      ('Not done', ClosureOutcome.notDone),
      ("Can't judge", ClosureOutcome.cantJudge),
    ]) {
      testWidgets(
        'the confirmation disclosure cannot be dismissed when the outcome is $label',
        (tester) async {
          final repository = await openReview(tester);
          expect(repository.state.outcomes, isEmpty);
          if (outcome != null) {
            await choose(tester, label);
            expect(repository.calls['saveOutcome']?['outcome'], outcome);
          }
          expectPersistentVisibilityDisclosure(
            tester,
            confirmationVisibilityCopy,
          );
        },
      );
    }

    testWidgets(
      'the disclosure cannot be dismissed and returns after reopening a saved review',
      (tester) async {
        final repository = await openReview(tester);
        final before = hasVisibilityDisclosure(confirmationVisibilityCopy);
        await choose(tester, 'Done');
        await tester.pumpWidget(const SizedBox.shrink());
        await openReview(tester, repository: repository);
        expect(
          tester.getSemantics(find.text('Done')).flagsCollection.isSelected,
          Tristate.isTrue,
        );
        expectPersistentVisibilityDisclosure(
          tester,
          confirmationVisibilityCopy,
        );
        expect(
          before,
          isTrue,
          reason: 'The notice also precedes the confirmation',
        );
      },
    );

    testWidgets(
      'the visibility sheet explains access and preserves the chosen outcome',
      (tester) async {
        useDisclosurePhoneSurface(tester);
        final observer = VisibilityRouteObserver();
        await openReview(tester, observer: observer);
        await choose(tester, 'Done');
        await openVisibilitySheet(tester, observer);
        expect(
          tester.getSemantics(find.text('Done')).flagsCollection.isSelected,
          Tristate.isTrue,
        );
      },
    );

    testWidgets(
      'Russian closure review discloses by-name confirmation and localizes the explanation',
      (tester) async {
        useDisclosurePhoneSurface(tester);
        final observer = VisibilityRouteObserver();
        await openReview(
          tester,
          locale: const Locale('ru'),
          observer: observer,
        );
        expectRussianVisibilityDisclosure(confirmationVisibilityCopy);
        final russian = await openVisibilitySheet(
          tester,
          observer,
          language: 'ru',
        );
        await openReview(tester, observer: observer);
        final english = await openVisibilitySheet(tester, observer);
        expectRussianVisibilitySheet(english, russian);
      },
    );
  });

  group('Final check action hierarchy', () {
    testWidgets('Save is secondary and Finish now is the filled action', (
      tester,
    ) async {
      await _pump(
        tester,
        _state(canCloseNow: true),
        locale: const Locale('en'),
      );
      expect(tester.takeException(), isNull);
      final save = _button(tester, 'Save');
      final finish = _button(tester, 'Finish now');
      final footerButtons = find.descendant(
        of: find.byType(ClosureFooter),
        matching: find.byType(FilledButton),
      );
      bool isTonal(FilledButton button) {
        final context = tester.element(find.byWidget(button));
        const tonal = FilledButton.tonal(onPressed: null, child: SizedBox());
        final variant = tonal.defaultStyleOf(context);
        final fallback = button.defaultStyleOf(context);
        final themed = button.themeStyleOf(context);
        return (button.style?.backgroundColor?.resolve({}) ??
                themed?.backgroundColor?.resolve({}) ??
                fallback.backgroundColor?.resolve({})) ==
            (tonal.themeStyleOf(context)?.backgroundColor?.resolve({}) ??
                variant.backgroundColor?.resolve({}));
      }

      expect(
        tester
            .widgetList<FilledButton>(footerButtons)
            .where((button) => !isTonal(button)),
        [finish],
      );
      expect(save.onPressed, isNotNull);
      expect(
        save is OutlinedButton || (save is FilledButton && isTonal(save)),
        isTrue,
        reason: 'Saving a story must not compete with finishing the request',
      );
    });

    testWidgets(
      'Finish now asks before writing only when returning to work is unavailable',
      (tester) async {
        const locale = Locale('en');
        final l10n = lookupL10n(locale);
        final reopenable = await _pump(
          tester,
          _state(canCloseNow: true, canReopen: true),
          locale: locale,
        );
        expect(find.text(l10n.closureAuthorReopen), findsOneWidget);
        await tester.tap(find.text(l10n.closureAuthorCloseNow));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(reopenable.calls['closeNow'], {'expectedEpoch': _epoch});
        await tester.pumpWidget(const SizedBox.shrink());
        final finalOnly = await _pump(
          tester,
          _state(canCloseNow: true),
          locale: locale,
        );
        expect(find.text(l10n.closureAuthorReopen), findsNothing);
        await tester.tap(find.text(l10n.closureAuthorCloseNow));
        await tester.pumpAndSettle();
        expect(
          finalOnly.calls['closeNow'],
          isNull,
          reason: 'Nothing is written before the author confirms',
        );
        final confirm = find.byType(AlertDialog);
        expect(confirm, findsOneWidget);
        final proceed = find.descendant(
          of: confirm,
          matching: find.byType(FilledButton),
        );
        expect(proceed, findsOneWidget);
        await tester.tap(proceed);
        await tester.pumpAndSettle();
        expect(finalOnly.calls['closeNow'], {'expectedEpoch': _epoch});
      },
    );
  });

  for (final language in ['en', 'ru']) {
    testWidgets(
      'author closure date copy shows deadline and early-close time ($language)',
      (tester) async {
        final locale = Locale(language);
        final l10n = lookupL10n(locale);
        final deadline = DateTime.utc(2030, 1, 10, 12);
        final early = DateTime.utc(2030, 1, 5, 12);
        await _pump(tester, _state(earlyCloseAt: early), locale: locale);
        final deadlineLabel = dates.formatShortDateTime(
          deadline,
          locale: language,
        );
        final earlyLabel = dates.formatShortDateTime(early, locale: language);
        expect(
          find.text(
            l10n.closureAuthorDeadline(deadlineLabel),
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            l10n.closureAuthorCloseEarlyHint(earlyLabel),
          ),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets('outcome picker: labels, hints, and expectedEpoch on write', (
    tester,
  ) async {
    final fake = await _pump(tester, _state());
    expect(find.text('Выполнено'), findsWidgets);
    expect(find.text('Не выполнено'), findsWidgets);
    expect(find.text('Не могу судить'), findsWidgets);
    expect(
      find.textContaining('убирает человека из твоего распределения'),
      findsOneWidget,
    );
    expect(find.textContaining('оставляет его в равной доле'), findsOneWidget);

    await tester.tap(_outcome('u1', 'Не выполнено'));
    await tester.pumpAndSettle();
    expect(fake.calls['saveOutcome'], {
      'expectedEpoch': _epoch,
      'helperId': 'u1',
      'outcome': ClosureOutcome.notDone,
    });
  });

  testWidgets('outcome picker is a vertical list at 360 px', (tester) async {
    await _pump(tester, _state());
    final done = tester.getTopLeft(_outcome('u1', 'Выполнено'));
    final notDone = tester.getTopLeft(_outcome('u1', 'Не выполнено'));
    final cant = tester.getTopLeft(_outcome('u1', 'Не могу судить'));
    expect(notDone.dy, greaterThan(done.dy));
    expect(cant.dy, greaterThan(notDone.dy));
    expect(notDone.dx, done.dx);
    expect(cant.dx, done.dx);
  });

  testWidgets('outcome toggles carry semantics label and selected state', (
    tester,
  ) async {
    await _pump(
      tester,
      _state(
        members: [_member('u1'), _member('u2')],
        outcomes: {'u1': ClosureOutcome.done},
      ),
    );
    final done = tester.getSemantics(_outcome('u1', 'Выполнено'));
    final notDone = tester.getSemantics(_outcome('u1', 'Не выполнено'));
    expect(done.label, contains('Name u1'));
    expect(done.hasFlag(SemanticsFlag.isSelected), isTrue);
    expect(notDone.hasFlag(SemanticsFlag.isSelected), isFalse);
  });

  testWidgets('«Вернуть поровну» sends split: null', (tester) async {
    final fake = await _pump(
      tester,
      _state(split: {'u1': 40, 'u2': 30, 'u3': 20, 'u4': 10}),
    );
    await tester.tap(find.text('Вернуть поровну'));
    await tester.pumpAndSettle();
    expect(fake.calls['saveAuthorSplit'], {
      'expectedEpoch': _epoch,
      'split': null,
    });
  });

  testWidgets('two members: explanatory text', (tester) async {
    await _pump(tester, _state(members: [_member('u1'), _member('u2')]));
    expect(
      // #733: reworded so it parses.
      find.text(
        'Доли задаёшь ты. Когда помощников двое, каждый по своему итогу '
        'поймёт и долю другого',
      ),
      findsOneWidget,
    );
  });

  testWidgets('story field has a hint when empty', (tester) async {
    await _pump(tester, _state());
    final field = tester.widget<TextField>(find.byType(TextField));
    final hint = field.decoration?.hintText ?? field.decoration?.helperText;
    expect(hint, isNotNull);
    expect(hint, isNotEmpty);
  });

  testWidgets('story field shows saved text and saves with expectedEpoch', (
    tester,
  ) async {
    final fake = await _pump(tester, _state(story: 'Old story'));
    expect(find.text('Old story'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'New story');
    await tester.tap(find.byKey(_k('closure.author.story.save')));
    await tester.pumpAndSettle();
    expect(fake.calls['saveStory'], {
      'expectedEpoch': _epoch,
      'body': 'New story',
    });
  });

  testWidgets('bookmark toggle per member sends setMark on/off', (
    tester,
  ) async {
    final fake = await _pump(tester, _state(myMarks: ['u2']));
    await tester.tap(_mark('u1'));
    await tester.pumpAndSettle();
    expect(fake.calls['setMark'], {
      'expectedEpoch': _epoch,
      'targetId': 'u1',
      'on': true,
    });
    await tester.tap(_mark('u2'));
    await tester.pumpAndSettle();
    expect(fake.calls['setMark'], {
      'expectedEpoch': _epoch,
      'targetId': 'u2',
      'on': false,
    });
  });

  testWidgets('each helper bookmark announces its name and changes its mark', (
    tester,
  ) async {
    final fake = await _pump(
      tester,
      _state(members: [_member('u1'), _member('u2')], myMarks: ['u2']),
    );
    for (final (id, marked) in [('u1', false), ('u2', true)]) {
      final row = find.byKey(_k('closure.author.member.$id'));
      expect(
        find.descendant(
          of: row,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Icon &&
                (widget.icon == Icons.bookmark ||
                    widget.icon == Icons.bookmark_border),
          ),
        ),
        findsOneWidget,
      );
      final bookmark = find.descendant(
        of: row,
        matching: find.bySemanticsLabel(RegExp('Name $id\\b.*закладк')),
      );
      expect(bookmark, findsOneWidget);
      final node = tester.getSemantics(bookmark);
      expect(node.hasFlag(SemanticsFlag.hasToggledState), isTrue);
      expect(node.hasFlag(SemanticsFlag.isToggled), marked);

      await tester.tap(bookmark);
      await tester.pumpAndSettle();
      expect(fake.calls['setMark'], {
        'expectedEpoch': _epoch,
        'targetId': id,
        'on': !marked,
      });
    }
  });

  testWidgets('footer: deadline shown, extend, close now disabled', (
    tester,
  ) async {
    final fake = await _pump(tester, _state());
    expect(
      find.textContaining(RegExp(r'10 янв|10\.01|янв\w* 10')),
      findsWidgets,
    );
    expect(_button(tester, 'Завершить сейчас').onPressed, isNull);
    expect(find.text('Вернуть в работу'), findsNothing);
    await tester.tap(find.text('Продлить на 7 дней'));
    await tester.pumpAndSettle();
    expect(fake.calls['extendClosure'], {'expectedEpoch': _epoch});
  });

  testWidgets('«Продлить на 7 дней» stays after one extension', (
    tester,
  ) async {
    await _pump(tester, _state(extensionsUsed: 1));
    expect(find.text('Продлить на 7 дней'), findsOneWidget);
  });

  testWidgets('«Продлить на 7 дней» is hidden after two extensions', (
    tester,
  ) async {
    await _pump(tester, _state(extensionsUsed: 2));
    expect(find.text('Продлить на 7 дней'), findsNothing);
    expect(find.text('Завершить сейчас'), findsOneWidget);
  });

  // #364 (TEST_DISPUTE, see run report): the early-close date is no longer
  // shown beside an ENABLED «Завершить сейчас»; it stays for a disabled one.
  testWidgets('footer: «Завершить сейчас» enabled by canCloseNow, no hint', (
    tester,
  ) async {
    final fake = await _pump(
      tester,
      _state(canCloseNow: true, earlyCloseAt: DateTime.utc(2030, 1, 5, 9)),
    );
    expect(find.textContaining('Можно закрыть раньше после'), findsNothing);
    await _finishNonReopenableCheck(tester);
    expect(fake.calls['closeNow'], {'expectedEpoch': _epoch});
  });

  testWidgets('footer: early-close hint while waiting on the review', (
    tester,
  ) async {
    await _pump(
      tester,
      _state(
        outcomes: {..._allDone, 'u4': ClosureOutcome.done},
        earlyCloseAt: DateTime.utc(2030, 1, 5, 9),
      ),
    );
    expect(_button(tester, 'Завершить сейчас').onPressed, isNull);
    expect(find.textContaining('Можно закрыть раньше после'), findsOneWidget);
    expect(
      find.textContaining('или когда все помощники ответят'),
      findsOneWidget,
    );
    expect(find.textContaining('Выберите итог'), findsNothing);
  });

  // #632: the footer follows the server's earlyCloseAt, not a client copy of
  // the server's small-episode size.
  group('#632: early-close hint follows the payload', () {
    final two = [_member('u1'), _member('u2')];

    testWidgets('two members with a date from the server: hint shown', (
      tester,
    ) async {
      await _pump(
        tester,
        _state(members: two, earlyCloseAt: DateTime.utc(2030, 1, 5, 9)),
      );
      expect(_button(tester, 'Завершить сейчас').onPressed, isNull);
      expect(find.textContaining('Можно закрыть раньше после'), findsOneWidget);
    });

    testWidgets('no date from the server: no hint', (tester) async {
      await _pump(
        tester,
        _state(outcomes: {..._allDone, 'u4': ClosureOutcome.done}),
      );
      expect(_button(tester, 'Завершить сейчас').onPressed, isNull);
      expect(find.textContaining('Можно закрыть раньше после'), findsNothing);
    });
  });

  group('#364: the only helper was removed after a Reopen', () {
    const pickHint =
        'Выберите итог для каждого помощника, чтобы завершить сейчас';
    final removed = [_member('u1', departure: 'removed')];

    testWidgets('unjudged: Finish now disabled, explains what to do', (
      tester,
    ) async {
      // Nobody is left to answer the review: the server sends no date (#632).
      await _pump(tester, _state(members: removed));
      expect(_button(tester, 'Завершить сейчас').onPressed, isNull);
      expect(find.text(pickHint), findsOneWidget);
      expect(find.textContaining('Можно закрыть раньше после'), findsNothing);
    });

    testWidgets('judged: hint gone, Finish now enabled, no date', (
      tester,
    ) async {
      final fake = await _pump(
        tester,
        _state(
          members: removed,
          outcomes: {'u1': ClosureOutcome.notDone},
          canCloseNow: true,
          earlyCloseAt: DateTime.utc(2030, 1, 5, 9),
        ),
      );
      expect(find.text(pickHint), findsNothing);
      expect(find.textContaining('Можно закрыть раньше после'), findsNothing);
      expect(_button(tester, 'Завершить сейчас').onPressed, isNotNull);
      await _finishNonReopenableCheck(tester);
      expect(fake.calls['closeNow'], {'expectedEpoch': _epoch});
    });
  });

  testWidgets('never shows who has answered', (tester) async {
    await _pump(
      tester,
      _state(
        canCloseNow: true,
        earlyCloseAt: DateTime.utc(2030, 1, 5, 9),
        outcomes: {'u1': ClosureOutcome.done},
      ),
    );
    expect(
      find.textContaining(
        RegExp(
          'ответил|проголосовал|answered|replied|voted',
          caseSensitive: false,
        ),
      ),
      findsNothing,
    );
    expect(find.textContaining(RegExp(r'\d+ из \d+|\d+ of \d+')), findsNothing);
  });

  testWidgets('«Вернуть в работу» appears with canReopen', (tester) async {
    final fake = await _pump(tester, _state(canReopen: true));
    await tester.tap(find.text('Вернуть в работу'));
    await tester.pumpAndSettle();
    expect(fake.calls['reopen'], {'expectedEpoch': _epoch});
  });

  testWidgets('members: actives first, leavers in order with their own label', (
    tester,
  ) async {
    await _pump(
      tester,
      _state(
        members: [
          _member('u1', departure: 'voluntary'),
          _member('u2', departure: 'removed'),
          _member('u3'),
          _member('u4'),
          _member('u5', departure: 'voluntary'),
        ],
      ),
      size: const Size(360, 2400),
    );
    double top(String id) => tester.getTopLeft(_name(id).first).dy;
    expect(top('u3'), lessThan(top('u4')));
    expect(top('u4'), lessThan(top('u1')));
    expect(top('u1'), lessThan(top('u2')));
    expect(top('u2'), lessThan(top('u5')));
    expect(find.text('ушёл'), findsNWidgets(2));
    expect(find.text('исключён'), findsOneWidget);
    double labelY(Finder f, int i) => tester.getCenter(f.at(i)).dy;
    // «ушёл» belongs to u1 and u5, «исключён» to u2.
    expect(
      labelY(find.text('ушёл'), 0),
      inInclusiveRange(top('u1'), top('u2')),
    );
    expect(
      labelY(find.text('исключён'), 0),
      inInclusiveRange(top('u2'), top('u5')),
    );
    expect(labelY(find.text('ушёл'), 1), greaterThanOrEqualTo(top('u5')));
  });

  testWidgets('split is locked until «Изменить распределение»', (tester) async {
    final fake = await _pump(tester, _state());
    expect(find.byType(Slider), findsNothing);
    await tester.tap(find.text('Изменить распределение'));
    await tester.pumpAndSettle();
    expect(fake.calls.containsKey('saveAuthorSplit'), isFalse);
    final sliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
    expect(sliders, hasLength(4));
    for (final s in sliders) {
      expect(s.value, 25, reason: 'equal values as the starting point');
      expect(s.min, 5);
      expect((s.max - s.min) / s.divisions!, 5);
    }
    await tester.tap(find.byKey(_k('closure.author.split.save')));
    await tester.pumpAndSettle();
    expect(fake.calls['saveAuthorSplit'], {
      'expectedEpoch': _epoch,
      'split': {'u1': 25, 'u2': 25, 'u3': 25, 'u4': 25},
    });
  });

  testWidgets('sliders cover only set A: notDone members get none', (
    tester,
  ) async {
    final fake = await _pump(
      tester,
      _state(
        members: [for (var i = 1; i <= 5; i++) _member('u$i')],
        outcomes: {'u5': ClosureOutcome.notDone},
      ),
      size: const Size(360, 2400),
    );
    await tester.tap(find.text('Изменить распределение'));
    await tester.pumpAndSettle();
    final sliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
    expect(sliders, hasLength(4));
    expect(sliders.map((s) => s.value), everyElement(25));
    await tester.tap(find.byKey(_k('closure.author.split.save')));
    await tester.pumpAndSettle();
    expect(fake.calls['saveAuthorSplit'], {
      'expectedEpoch': _epoch,
      'split': {'u1': 25, 'u2': 25, 'u3': 25, 'u4': 25},
    });
  });

  group('#489 an unjudged voluntary leaver', () {
    final members = [
      _member('u1'),
      _member('u2'),
      _member('u3'),
      _member('u4', departure: 'voluntary'),
    ];

    List<double> sliderValues(WidgetTester tester) => [
      for (final s in tester.widgetList<Slider>(find.byType(Slider))) s.value,
    ];

    testWidgets('gets no slider and is left out of the saved split', (
      tester,
    ) async {
      final fake = await _pump(tester, _state(members: members));
      await tester.tap(find.text('Изменить распределение'));
      await tester.pumpAndSettle();
      expect(sliderValues(tester), [35, 35, 30]);
      await tester.tap(find.byKey(_k('closure.author.split.save')));
      await tester.pumpAndSettle();
      expect(fake.calls['saveAuthorSplit'], {
        'expectedEpoch': _epoch,
        'split': {'u1': 35, 'u2': 35, 'u3': 30},
      });
    });

    testWidgets('a saved split that still covers them is carried over '
        'like the server (35/35/10 + 20 -> 45/45/10)', (tester) async {
      await _pump(
        tester,
        _state(
          members: members,
          split: {'u1': 35, 'u2': 35, 'u3': 10, 'u4': 20},
        ),
      );
      expect(find.text('Name u1 — 45%'), findsOneWidget);
      expect(find.text('Name u3 — 10%'), findsOneWidget);
      expect(find.textContaining('Name u4 —'), findsNothing);
      await tester.tap(find.text('Изменить распределение'));
      await tester.pumpAndSettle();
      expect(sliderValues(tester), [45, 45, 10]);
    });

    testWidgets('comes back to the sliders once the author marks them', (
      tester,
    ) async {
      final fake = await _pump(tester, _state(members: members));
      await tester.tap(find.text('Изменить распределение'));
      await tester.pumpAndSettle();
      expect(sliderValues(tester), hasLength(3));
      fake.state = _state(
        members: members,
        outcomes: {'u4': ClosureOutcome.done},
      );
      await tester.tap(_outcome('u4', 'Выполнено'));
      await tester.pumpAndSettle();
      expect(fake.calls['saveOutcome']?['helperId'], 'u4');
      expect(sliderValues(tester), [25, 25, 25, 25]);
    });

    testWidgets('preview bars use the renormalized split', (tester) async {
      await _pump(
        tester,
        _state(
          members: members,
          split: {'u1': 35, 'u2': 35, 'u3': 10, 'u4': 20},
        ),
      );
      final want = silentPreview(
        beaconId: _beaconId,
        outcomes: {
          'u1': null,
          'u2': null,
          'u3': null,
          'u4': ClosureOutcome.notDone,
        },
        split: {'u1': 45, 'u2': 45, 'u3': 10},
      );
      _expectRatios(tester, [want['u1']!, want['u2']!, want['u3']!]);
      expect(_barWidth(tester, 'u4'), 0);
    });
  });

  testWidgets('sliders enforce min 5, steps of 5 and a 100 total', (
    tester,
  ) async {
    final fake = await _pump(tester, _state());
    await tester.tap(find.text('Изменить распределение'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Slider).first, const Offset(-2000, 0));
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(find.byType(Slider).first).value, 5);
    await tester.drag(find.byType(Slider).first, const Offset(2000, 0));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Slider>(find.byType(Slider).first).value,
      lessThanOrEqualTo(85),
      reason: 'the other three keep at least 5 each',
    );
    await tester.drag(find.byType(Slider).at(1), const Offset(30, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_k('closure.author.split.save')));
    await tester.pumpAndSettle();
    final split = fake.calls['saveAuthorSplit']!['split']! as Map<String, int>;
    expect(split.values.fold<int>(0, (a, b) => a + b), 100);
    expect(split.values.every((v) => v % 5 == 0 && v >= 5), isTrue);
  });

  testWidgets('|A| > 20 disables the split and explains why', (tester) async {
    await _pump(
      tester,
      _state(
        members: [
          for (var i = 0; i < 21; i++)
            _member('m$i', name: 'Helper ${i + 101}'),
        ],
      ),
      size: const Size(360, 4000),
    );
    expect(_button(tester, 'Изменить распределение').onPressed, isNull);
    expect(find.byType(Slider), findsNothing);
    expect(find.textContaining(_standalone20), findsOneWidget);
  });

  testWidgets('22 members with |A| = 21 is still disabled', (tester) async {
    await _pump(
      tester,
      _state(
        members: [
          for (var i = 0; i < 22; i++)
            _member('m$i', name: 'Helper ${i + 101}'),
        ],
        outcomes: {'m0': ClosureOutcome.notDone},
      ),
      size: const Size(360, 4000),
    );
    expect(_button(tester, 'Изменить распределение').onPressed, isNull);
  });

  testWidgets('22 members with |A| = 20 keeps the split available', (
    tester,
  ) async {
    await _pump(
      tester,
      _state(
        members: [
          for (var i = 0; i < 22; i++)
            _member('m$i', name: 'Helper ${i + 101}'),
        ],
        outcomes: {
          'm0': ClosureOutcome.notDone,
          'm1': ClosureOutcome.notDone,
        },
      ),
      size: const Size(360, 4000),
    );
    expect(_button(tester, 'Изменить распределение').onPressed, isNotNull);
    expect(find.textContaining(_standalone20), findsNothing);
  });

  testWidgets('live preview bars match server vector V2 (70/20/10)', (
    tester,
  ) async {
    await _pump(
      tester,
      _state(
        members: [_member('u1'), _member('u2'), _member('u3')],
        outcomes: _allDone,
        split: {'u1': 70, 'u2': 20, 'u3': 10},
      ),
    );
    expect(
      find.text('Что получит каждый помощник по умолчанию'),
      findsOneWidget,
    );
    expect(_name('u1'), findsWidgets);
    _expectRatios(tester, [0.3856, 0.2074, 0.1069]);
  });

  testWidgets('live preview bars match server vector V1 (equal)', (
    tester,
  ) async {
    await _pump(
      tester,
      _state(
        members: [_member('u1'), _member('u2'), _member('u3')],
        outcomes: _allDone,
      ),
    );
    _expectRatios(tester, [0.2333, 0.2333, 0.2333]);
  });

  testWidgets('live preview follows a changed outcome (V8)', (tester) async {
    final fake = await _pump(
      tester,
      _state(
        members: [_member('u1'), _member('u2'), _member('u3')],
        outcomes: _allDone,
      ),
    );
    fake.state = _state(
      members: [_member('u1'), _member('u2'), _member('u3')],
      outcomes: {
        'u1': ClosureOutcome.done,
        'u2': ClosureOutcome.notDone,
        'u3': ClosureOutcome.notDone,
      },
    );
    await tester.tap(_outcome('u2', 'Не выполнено'));
    await tester.pumpAndSettle();
    expect(_barWidth(tester, 'u1'), greaterThan(0));
    expect(_barWidth(tester, 'u2'), 0);
    expect(_barWidth(tester, 'u3'), 0);
  });

  testWidgets('live preview follows a changed split (V1 -> V2)', (
    tester,
  ) async {
    final fake = await _pump(
      tester,
      _state(
        members: [_member('u1'), _member('u2'), _member('u3')],
        outcomes: _allDone,
      ),
    );
    fake.state = _state(
      members: [_member('u1'), _member('u2'), _member('u3')],
      outcomes: _allDone,
      split: {'u1': 70, 'u2': 20, 'u3': 10},
    );
    await tester.tap(_outcome('u1', 'Выполнено'));
    await tester.pumpAndSettle();
    _expectRatios(tester, [0.3856, 0.2074, 0.1069]);
  });

  group('staleEpoch on every write reloads and shows a snackbar', () {
    final cases =
        <
          String,
          ({ClosureState state, Future<void> Function(WidgetTester) act})
        >{
          'outcome': (
            state: _state(),
            act: (t) => t.tap(_outcome('u1', 'Выполнено')),
          ),
          'mark': (state: _state(), act: (t) => t.tap(_mark('u1'))),
          'reset split': (
            state: _state(split: {'u1': 40, 'u2': 30, 'u3': 20, 'u4': 10}),
            act: (t) => t.tap(find.text('Вернуть поровну')),
          ),
          'extend': (
            state: _state(),
            act: (t) => t.tap(find.text('Продлить на 7 дней')),
          ),
          'close now': (
            state: _state(canCloseNow: true),
            act: _finishNonReopenableCheck,
          ),
          'reopen': (
            state: _state(canReopen: true),
            act: (t) => t.tap(find.text('Вернуть в работу')),
          ),
          'story': (
            state: _state(),
            act: (t) async {
              await t.enterText(find.byType(TextField), 'x');
              await t.tap(find.byKey(_k('closure.author.story.save')));
            },
          ),
          'split save': (
            state: _state(),
            act: (t) async {
              await t.tap(find.text('Изменить распределение'));
              await t.pumpAndSettle();
              await t.tap(find.byKey(_k('closure.author.split.save')));
            },
          ),
        };
    for (final e in cases.entries) {
      testWidgets(e.key, (tester) async {
        final fake = await _pump(
          tester,
          e.value.state,
          size: const Size(360, 2400),
        );
        expect(fake.fetchCount, 1);
        fake.throwOnWrite = const ClosureStaleEpochException();
        await e.value.act(tester);
        await tester.pumpAndSettle();
        expect(fake.fetchCount, 2);
        expect(find.byType(SnackBar), findsOneWidget);
      });
    }
  });

  testWidgets('12 members at 360x800: scrolling shows no layout exception', (
    tester,
  ) async {
    await _pump(
      tester,
      _state(
        members: [
          for (var i = 0; i < 12; i++)
            _member('u$i', name: 'Very long display name number $i of twelve'),
        ],
        canCloseNow: true,
      ),
      size: const Size(360, 800),
    );
    expect(tester.takeException(), isNull);
    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('Very long display name number 11 of twelve'),
      300,
      scrollable: scrollable,
    );
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text('Завершить сейчас'),
      300,
      scrollable: scrollable,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('focus order, locked split: rows, split, story, footer', (
    tester,
  ) async {
    await _pump(
      tester,
      _state(
        members: [_member('u1'), _member('u2')],
        split: {'u1': 60, 'u2': 40},
        story: 'story',
        canCloseNow: true,
        canReopen: true,
      ),
      size: const Size(360, 2400),
    );
    await _expectFocusGroups(tester, [
      [
        _outcome('u1', 'Выполнено'),
        _outcome('u1', 'Не выполнено'),
        _outcome('u1', 'Не могу судить'),
        _mark('u1'),
      ],
      [
        _outcome('u2', 'Выполнено'),
        _outcome('u2', 'Не выполнено'),
        _outcome('u2', 'Не могу судить'),
        _mark('u2'),
      ],
      [find.text('Изменить распределение'), find.text('Вернуть поровну')],
      [find.byType(TextField), find.byKey(_k('closure.author.story.save'))],
      [
        find.text('Продлить на 7 дней'),
        find.text('Завершить сейчас'),
        find.text('Вернуть в работу'),
      ],
    ]);
  });

  testWidgets('focus order, unlocked split: sliders and save before story', (
    tester,
  ) async {
    await _pump(
      tester,
      _state(
        members: [_member('u1'), _member('u2')],
        story: 'story',
        canCloseNow: true,
      ),
      size: const Size(360, 2400),
    );
    await tester.tap(find.text('Изменить распределение'));
    await tester.pumpAndSettle();
    await _expectFocusGroups(tester, [
      [
        _outcome('u1', 'Выполнено'),
        _outcome('u1', 'Не выполнено'),
        _outcome('u1', 'Не могу судить'),
        _mark('u1'),
      ],
      [
        _outcome('u2', 'Выполнено'),
        _outcome('u2', 'Не выполнено'),
        _outcome('u2', 'Не могу судить'),
        _mark('u2'),
      ],
      [find.byType(Slider).at(0)],
      [find.byType(Slider).at(1)],
      [find.byKey(_k('closure.author.split.save'))],
      [find.byType(TextField), find.byKey(_k('closure.author.story.save'))],
      [find.text('Продлить на 7 дней'), find.text('Завершить сейчас')],
    ]);
  });
}
