import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/invite_seed_prompt_state.dart';
import 'package:tentura/domain/capability/prompt_state_value.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/updates/domain/use_case/invite_accepted_setup_case.dart';
import 'package:tentura/features/updates/ui/widget/invite_accepted_setup_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/phone_surface.dart';
import '../../support/statement_copy.dart';

final class _FakeSetupCase implements InviteAcceptedSetupPort {
  final List<Exception?> renameOutcomes = [];
  final List<Exception?> skipOutcomes = [];

  Completer<void>? skipGate;

  int skipCalls = 0;
  final List<String> renamedNames = [];

  Exception? _take(List<Exception?> outcomes) =>
      outcomes.isEmpty ? null : outcomes.removeAt(0);

  @override
  Future<void> rename({
    required String subjectId,
    required String privateName,
  }) async {
    renamedNames.add(privateName);
    if (_take(renameOutcomes) case final error?) throw error;
  }

  @override
  Future<void> skip(String subjectId) async {
    skipCalls++;
    await skipGate?.future;
    if (_take(skipOutcomes) case final error?) throw error;
  }

  @override
  Future<Map<String, InviteSeedPromptState>> fetchPrompts(
    Set<String> subjectIds,
  ) async => {};

  // Nothing else may be asked of the sheet's port in these tests.
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A button that confirms the typed private name.
final _confirmName = find.byWidgetPredicate(
  (widget) =>
      widget is Text &&
      RegExp(
        r'^(Save( (private )?name)?|Done|OK|Сохранить( имя)?|Готово|ОК)$',
      ).hasMatch(widget.data ?? ''),
);

final _changeName = find.byKey(
  TestIds.key(TestIds.inviteAcceptedSetupChangePrivateName),
);
final _nameField = find.descendant(
  of: find.byKey(TestIds.key(TestIds.inviteAcceptedSetupPrivateName)),
  matching: find.byType(EditableText),
  matchRoot: true,
);
final _skip = find.byKey(TestIds.key(TestIds.inviteAcceptedSetupSkip));
final _close = find.byKey(TestIds.key(TestIds.inviteAcceptedSetupClose));
final _sheet = find.byType(InviteAcceptedSetupSheet);

String _nameText(WidgetTester tester) =>
    tester.widget<EditableText>(_nameField).controller.text;

Future<void> _tapVisible(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull, reason: 'after tapping $target');
}

Future<void> _enterName(WidgetTester tester, String name) async {
  await _tapVisible(tester, _changeName);
  await tester.ensureVisible(_nameField);
  await tester.pumpAndSettle();
  await tester.enterText(_nameField, name);
  await tester.pumpAndSettle();
}

/// Confirms the typed name, by its button or else from the keyboard.
Future<void> _confirm(WidgetTester tester) async {
  if (_confirmName.evaluate().isNotEmpty) {
    await _tapVisible(tester, _confirmName);
  } else {
    await tester.showKeyboard(_nameField);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }
}

void main() {
  final l10n = L10nEn();
  const prompt = InviteSeedPromptState(
    inviterUserId: 'inviter-1',
    inviteeUserId: 'invitee-1',
    state: PromptStateValue.pending,
  );
  late _FakeSetupCase setupCase;
  InviteAcceptedSetupResult? result;

  setUp(() {
    setupCase = _FakeSetupCase();
    result = null;
  });

  Future<void> pumpAndOpen(
    WidgetTester tester, {
    Profile profile = const Profile(
      id: 'invitee-1',
      displayName: 'Carol',
    ),
    Size size = const Size(390, 844),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: MediaQuery(
          data: MediaQueryData(size: size),
          child: TenturaResponsiveScope(
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await InviteAcceptedSetupSheet.show(
                      context: context,
                      subjectId: 'invitee-1',
                      profile: profile,
                      prompt: prompt,
                      setupCase: setupCase,
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  group('contents', () {
    testWidgets('asks for a statement or Skip, with no tags to choose', (
      tester,
    ) async {
      await pumpAndOpen(tester);

      for (final copy in [
        RegExp(r'^Carol joined Tentura$'),
        RegExp(r'^Accepted your invitation$'),
        RegExp(r'^What can Carol help with\?$'),
        RegExp(
          r'^Write a short example\. Carol decides whether to publish it\.$',
        ),
        RegExp(r'^Write about Carol$'),
        RegExp(r'^Change private name$'),
        RegExp(r'^Skip$'),
      ]) {
        expect(
          find.textContaining(copy, findRichText: true),
          findsOneWidget,
          reason: copy.pattern,
        );
      }
      expect(
        find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == 'CapabilityChipSet',
        ),
        findsNothing,
      );
      expect(find.byType(RawChip), findsNothing);
      expect(find.text(l10n.inviteAcceptedSetupSave), findsNothing);
      expect(
        find.text(
          l10n.localeName == 'ru'
              ? 'Теги, которые вы ставите, помогают другим находить Carol для запросов. Никто не видит, кто какой тег поставил.'
              : 'Tags you give help others find Carol for requests. Others never see who gave which tag.',
        ),
        findsNothing,
      );
    });
  });

  group('private name', () {
    for (final (from, profile, initial) in [
      (
        'the private name already given',
        const Profile(
          id: 'invitee-1',
          displayName: 'Carol',
          contactName: 'Caz',
        ),
        'Caz',
      ),
      (
        'the public name when there is no private one',
        const Profile(id: 'invitee-1', displayName: 'Carol'),
        'Carol',
      ),
    ]) {
      testWidgets('starts from $from and says who sees it', (tester) async {
        await pumpAndOpen(tester, profile: profile);
        await _tapVisible(tester, _changeName);

        expect(_nameText(tester), initial);
        expect(
          find.text(l10n.inviteAcceptedSetupPrivateNameHelper),
          findsOneWidget,
        );
      });
    }

    testWidgets('once saved is no unsaved change: closing asks nothing', (
      tester,
    ) async {
      await pumpAndOpen(tester);
      await _enterName(tester, 'Mum');
      await _confirm(tester);
      expect(setupCase.renamedNames, ['Mum']);

      await _tapVisible(tester, _close);

      expect(find.text(l10n.inviteAcceptedSetupDiscardTitle), findsNothing);
      expect(_sheet, findsNothing);
      expect(setupCase.skipCalls, 0);
    });

    testWidgets('that cannot be saved is kept and can be tried again', (
      tester,
    ) async {
      setupCase.renameOutcomes.add(Exception('rename failed'));
      await pumpAndOpen(tester);
      await _enterName(tester, 'Mum');
      await _confirm(tester);

      expect(
        find.textContaining(RegExp('Couldn.t save the private name')),
        findsOneWidget,
      );
      expect(_nameText(tester), 'Mum');
      expect(_sheet, findsOneWidget);

      await _confirm(tester);
      expect(setupCase.renamedNames, ['Mum', 'Mum']);
      expect(
        find.textContaining(RegExp('Couldn.t save the private name')),
        findsNothing,
      );
    });
  });

  group('Skip', () {
    testWidgets('drops a private name that was not confirmed', (tester) async {
      await pumpAndOpen(tester);
      await _enterName(tester, 'Mum');

      await _tapVisible(tester, _skip);

      expect(setupCase.skipCalls, 1);
      expect(setupCase.renamedNames, isEmpty);
      expect(result?.action, InviteAcceptedSetupAction.skipped);
      expect(result?.profile.contactName, isEmpty);
    });

    testWidgets('keeps a private name that was saved', (tester) async {
      await pumpAndOpen(tester);
      await _enterName(tester, 'Mum');
      await _confirm(tester);

      await _tapVisible(tester, _skip);

      expect(setupCase.renamedNames, ['Mum']);
      expect(setupCase.skipCalls, 1);
      expect(result?.profile.contactName, 'Mum');
    });

    testWidgets('under way cannot be sent twice or dismissed', (tester) async {
      final gate = setupCase.skipGate = Completer<void>();
      await pumpAndOpen(tester);
      await tester.tap(_skip);
      await tester.pump();

      await tester.tap(_skip, warnIfMissed: false);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(seconds: 1));
      expect(setupCase.skipCalls, 1);
      expect(_sheet, findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();
      expect(result?.action, InviteAcceptedSetupAction.skipped);
    });

    testWidgets('that fails keeps the sheet and says so', (tester) async {
      setupCase.skipOutcomes.add(Exception('skip failed'));
      await pumpAndOpen(tester);

      await _tapVisible(tester, _skip);

      expect(find.text(l10n.inviteAcceptedSetupSkipError), findsOneWidget);
      expect(_sheet, findsOneWidget);
    });
  });

  group('dismiss guard', () {
    Future<void> makeDirty(WidgetTester tester) => _enterName(tester, 'Mum');

    Future<void> expectDiscardAndConfirm(WidgetTester tester) async {
      expect(
        find.text(l10n.inviteAcceptedSetupDiscardTitle),
        findsOneWidget,
      );
      await tester.tap(find.text(l10n.inviteAcceptedSetupDiscardConfirm));
      await tester.pumpAndSettle();
      expect(_sheet, findsNothing);
      expect(setupCase.renamedNames, isEmpty);
      expect(setupCase.skipCalls, 0);
      expect(result, isNull);
    }

    testWidgets('barrier tap confirms discard and leaves prompt untouched', (
      tester,
    ) async {
      await pumpAndOpen(tester);
      await makeDirty(tester);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await expectDiscardAndConfirm(tester);
    });

    testWidgets('system back confirms discard and leaves prompt untouched', (
      tester,
    ) async {
      await pumpAndOpen(tester);
      await makeDirty(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await expectDiscardAndConfirm(tester);
    });

    testWidgets('drag dismissal confirms discard and leaves prompt untouched', (
      tester,
    ) async {
      await pumpAndOpen(tester);
      await makeDirty(tester);
      await tester.drag(
        find.byKey(TestIds.key(TestIds.inviteAcceptedSetupDragHandle)),
        const Offset(0, 200),
      );
      await tester.pumpAndSettle();
      await expectDiscardAndConfirm(tester);
    });

    testWidgets('explicit close confirms discard and can keep editing', (
      tester,
    ) async {
      await pumpAndOpen(tester);
      await makeDirty(tester);
      await tester.tap(
        _close,
      );
      await tester.pumpAndSettle();

      expect(
        find.text(l10n.inviteAcceptedSetupDiscardTitle),
        findsOneWidget,
      );
      await tester.tap(
        find.text(l10n.inviteAcceptedSetupDiscardKeepEditing),
      );
      await tester.pumpAndSettle();
      expect(_sheet, findsOneWidget);
      expect(result, isNull);
    });
  });

  // #603 (follow-up of #356): the private-name field counted and capped
  // characters while the validator and the server count UTF-16 code units,
  // so an emoji name the counter showed as 25/32 was refused on Save.
  group('private name code-unit cap', () {
    // 25 characters, 39 code units; its longest fitting prefix is 31 units.
    final typed = 'Van friend ${'🚐' * 14}';
    final fits = 'Van friend ${'🚐' * 10}';

    testWidgets('emoji name is capped at 32 code units and saves', (
      tester,
    ) async {
      await pumpAndOpen(tester);
      await _enterName(tester, typed);

      expect(_nameText(tester), fits);
      expect(find.text('31/32'), findsOneWidget);
      expect(find.text('25/32'), findsNothing);

      await _confirm(tester);

      expect(find.text(l10n.displayNameTooLong), findsNothing);
      expect(setupCase.renamedNames, [fits]);
    });

    testWidgets('a cap inside an emoji drops the whole emoji', (tester) async {
      await pumpAndOpen(tester);
      await _enterName(tester, '${'a' * 31}🚐');

      expect(_nameText(tester), 'a' * 31);
      expect(find.text('31/32'), findsOneWidget);
    });
  });

  const ru = Locale('ru');
  for (final textScale in [1.0, 1.3]) {
    group('Russian on a 375×667 phone at text scale $textScale', () {
      var closed = false;

      Future<void> openSheet(WidgetTester tester) async {
        closed = false;
        // The view and the platform text scale (not a MediaQuery around the
        // home page) so that the modal route sees the phone too.
        tester.view.physicalSize = kPhoneSurface;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        await tester.pumpWidget(
          MaterialApp(
            locale: ru,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            theme: TenturaTheme.light(),
            builder: (_, child) => TenturaResponsiveScope(child: child!),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await InviteAcceptedSetupSheet.show(
                      context: context,
                      subjectId: 'invitee-1',
                      profile: const Profile(
                        id: 'invitee-1',
                        displayName: 'Carol',
                      ),
                      prompt: prompt,
                      setupCase: setupCase,
                    );
                    closed = true;
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(_sheet, findsOneWidget);
        expect(
          MediaQuery.textScalerOf(tester.element(_sheet)).scale(10),
          closeTo(10 * textScale, 0.001),
        );
        expect(tester.takeException(), isNull, reason: 'on opening the sheet');
      }

      void expectTappableInPlace(WidgetTester tester, Finder finder) {
        expect(finder.hitTestable(), findsOneWidget);
        final rect = tester.getRect(finder);
        expect(rect.left, greaterThanOrEqualTo(0), reason: '$finder');
        expect(rect.top, greaterThanOrEqualTo(0), reason: '$finder');
        expect(
          rect.right,
          lessThanOrEqualTo(kPhoneSurface.width),
          reason: '$finder',
        );
        expect(
          rect.bottom,
          lessThanOrEqualTo(kPhoneSurface.height),
          reason: '$finder',
        );
      }

      testWidgets('the title and actions are shown in full', (tester) async {
        await openSheet(tester);

        for (final english in [
          RegExp(r'^\{\w+\} joined Tentura$'),
          RegExp(r'^What can \{\w+\} help with\?$'),
          RegExp(r'^Write about \{\w+\}$'),
          RegExp(r'^Skip$'),
        ]) {
          final text = find.descendant(
            of: _sheet,
            matching: findMessage(english, ru),
          );
          expect(text, findsOneWidget, reason: english.pattern);
          await tester.ensureVisible(text);
          await tester.pumpAndSettle();
          expectTappableInPlace(tester, text);
          final paragraph = tester.renderObject<RenderParagraph>(text);
          expect(
            paragraph.didExceedMaxLines,
            isFalse,
            reason: english.pattern,
          );
          expect(
            paragraph.getMaxIntrinsicHeight(paragraph.size.width),
            lessThanOrEqualTo(paragraph.size.height + 0.5),
            reason: '${english.pattern} is clipped at the bottom',
          );
        }
        expectTappableInPlace(tester, _close);
      });

      testWidgets('Skip is tappable without scrolling and skips the invitee', (
        tester,
      ) async {
        await openSheet(tester);
        expectTappableInPlace(tester, _skip);

        await tester.tap(_skip);
        await tester.pumpAndSettle();

        expect(setupCase.skipCalls, 1);
        expect(result?.action, InviteAcceptedSetupAction.skipped);
        expect(_sheet, findsNothing);
      });

      testWidgets('a private name can be scrolled to, entered and saved', (
        tester,
      ) async {
        await openSheet(tester);
        expect(find.text('Изменить личное имя'), findsOneWidget);
        await _enterName(tester, 'Мама');
        expect(find.text('Личное имя'), findsOneWidget);

        await _confirm(tester);

        expect(setupCase.renamedNames, ['Мама']);
      });

      testWidgets('the close button dismisses an unchanged sheet', (
        tester,
      ) async {
        await openSheet(tester);
        expectTappableInPlace(tester, _close);

        await tester.tap(_close);
        await tester.pumpAndSettle();

        expect(_sheet, findsNothing);
        expect(closed, isTrue);
        expect(result, isNull);
        expect(setupCase.skipCalls, 0);
      });
    });
  }
}
