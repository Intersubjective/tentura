import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/invite_seed_prompt_state.dart';
import 'package:tentura/domain/capability/prompt_state_value.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/capability/ui/widget/capability_chip_set.dart';
import 'package:tentura/features/updates/domain/use_case/invite_accepted_setup_case.dart';
import 'package:tentura/features/updates/ui/widget/invite_accepted_setup_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/phone_surface.dart';

final class _FakeSetupCase implements InviteAcceptedSetupPort {
  final List<Exception?> renameOutcomes = [];
  final List<Exception?> answerOutcomes = [];
  final List<Exception?> skipOutcomes = [];

  Completer<void>? answerGate;

  int renameCalls = 0;
  int answerCalls = 0;
  int skipCalls = 0;
  final List<String> renamedNames = [];
  final List<List<String>> answers = [];

  Exception? _take(List<Exception?> outcomes) =>
      outcomes.isEmpty ? null : outcomes.removeAt(0);

  @override
  Future<void> rename({
    required String subjectId,
    required String privateName,
  }) async {
    renameCalls++;
    renamedNames.add(privateName);
    if (_take(renameOutcomes) case final error?) throw error;
  }

  @override
  Future<void> answer({
    required String subjectId,
    required List<String> slugs,
  }) async {
    answerCalls++;
    answers.add(List<String>.from(slugs));
    await answerGate?.future;
    if (_take(answerOutcomes) case final error?) throw error;
  }

  @override
  Future<void> skip(String subjectId) async {
    skipCalls++;
    if (_take(skipOutcomes) case final error?) throw error;
  }

  @override
  Future<Profile> fetchProfile(String subjectId) => throw UnimplementedError();

  @override
  Future<InviteSeedPromptState> fetchPrompt(String subjectId) =>
      throw UnimplementedError();

  @override
  Future<Map<String, InviteSeedPromptState>> fetchPrompts(
    Set<String> subjectIds,
  ) async => {};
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

  void selectCapability(WidgetTester tester, [String slug = 'transport']) {
    tester.widget<CapabilityChipSet>(find.byType(CapabilityChipSet)).onChanged({
      slug,
    });
  }

  Future<void> enableAndEnterPrivateName(
    WidgetTester tester,
    String name,
  ) async {
    final changeName = find.byKey(
      TestIds.key(TestIds.inviteAcceptedSetupChangePrivateName),
    );
    await tester.ensureVisible(changeName);
    await tester.pumpAndSettle();
    await tester.tap(changeName);
    await tester.pumpAndSettle();
    final privateName = find.byKey(
      TestIds.key(TestIds.inviteAcceptedSetupPrivateName),
    );
    await tester.ensureVisible(privateName);
    await tester.pumpAndSettle();
    await tester.enterText(privateName, name);
    await tester.pump();
  }

  Future<void> tapSave(WidgetTester tester) async {
    await tester.tap(
      find.byKey(TestIds.key(TestIds.inviteAcceptedSetupSave)),
    );
    await tester.pumpAndSettle();
  }

  group('selection and private name', () {
    testWidgets('shows routing disclosure for the invitee', (tester) async {
      await pumpAndOpen(tester);
      expect(
        tester
            .widget<TenturaSheetHeader>(find.byType(TenturaSheetHeader))
            .title,
        l10n.inviteAcceptedSetupTitle,
      );
      expect(
        find.text(l10n.capabilityTagsDisclosure('Carol')),
        findsOneWidget,
      );
    });

    testWidgets('selector is capped at three and Save validates empty choice', (
      tester,
    ) async {
      await pumpAndOpen(tester);

      expect(
        tester
            .widget<CapabilityChipSet>(find.byType(CapabilityChipSet))
            .maxSelection,
        3,
      );
      tester
          .widget<CapabilityChipSet>(find.byType(CapabilityChipSet))
          .onChanged({'transport', 'storage', 'pickup_delivery'});
      await tester.pumpAndSettle();
      final fourthChip = find.byKey(
        TestIds.key(TestIds.capabilityChip('tools')),
      );
      if (fourthChip.evaluate().isEmpty) {
        await tester.tap(find.text(l10n.capabilityGroupLogistics));
        await tester.pumpAndSettle();
      }
      expect(tester.widget<FilterChip>(fourthChip).onSelected, isNull);

      tester
          .widget<CapabilityChipSet>(find.byType(CapabilityChipSet))
          .onChanged({});
      await tester.pump();
      await tapSave(tester);

      expect(
        find.text(l10n.inviteAcceptedSetupSelectCapabilityError),
        findsOneWidget,
      );
      expect(setupCase.answerCalls, 0);
      expect(find.byType(InviteAcceptedSetupSheet), findsOneWidget);
    });

    testWidgets('private name starts from current private name', (
      tester,
    ) async {
      await pumpAndOpen(
        tester,
        profile: const Profile(
          id: 'invitee-1',
          displayName: 'Carol',
          contactName: 'Caz',
        ),
      );
      final changeName = find.byKey(
        TestIds.key(TestIds.inviteAcceptedSetupChangePrivateName),
      );
      await tester.ensureVisible(changeName);
      await tester.pumpAndSettle();
      await tester.tap(changeName);
      await tester.pumpAndSettle();

      final field = tester.widget<TextFormField>(
        find.byKey(TestIds.key(TestIds.inviteAcceptedSetupPrivateName)),
      );
      expect(field.controller?.text, 'Caz');
    });

    testWidgets('private name falls back to public name', (tester) async {
      await pumpAndOpen(tester);
      final changeName = find.byKey(
        TestIds.key(TestIds.inviteAcceptedSetupChangePrivateName),
      );
      await tester.ensureVisible(changeName);
      await tester.pumpAndSettle();
      await tester.tap(changeName);
      await tester.pumpAndSettle();

      final field = tester.widget<TextFormField>(
        find.byKey(TestIds.key(TestIds.inviteAcceptedSetupPrivateName)),
      );
      expect(field.controller?.text, 'Carol');
    });

    testWidgets('Skip discards capability and private-name edits', (
      tester,
    ) async {
      await pumpAndOpen(tester);
      selectCapability(tester);
      await tester.pump();
      await enableAndEnterPrivateName(tester, 'Mum');

      await tester.tap(
        find.byKey(TestIds.key(TestIds.inviteAcceptedSetupSkip)),
      );
      await tester.pumpAndSettle();

      expect(setupCase.skipCalls, 1);
      expect(setupCase.renameCalls, 0);
      expect(setupCase.answerCalls, 0);
      expect(result?.action, InviteAcceptedSetupAction.skipped);
      expect(result?.profile.contactName, isEmpty);
    });
  });

  testWidgets('saving shows progress and disables both footer buttons', (
    tester,
  ) async {
    final gate = setupCase.answerGate = Completer<void>();
    await pumpAndOpen(tester);
    selectCapability(tester);
    await tester.pump();
    final save = find.byKey(TestIds.key(TestIds.inviteAcceptedSetupSave));
    final skip = find.byKey(TestIds.key(TestIds.inviteAcceptedSetupSkip));

    await tester.tap(save);
    await tester.pump();

    expect(
      find.descendant(
        of: save,
        matching: find.byType(TenturaCircularProgress),
      ),
      findsOneWidget,
    );
    expect(tester.widget<ButtonStyleButton>(save).onPressed, isNull);
    expect(tester.widget<ButtonStyleButton>(skip).onPressed, isNull);

    gate.complete();
    await tester.pumpAndSettle();
    expect(result?.action, InviteAcceptedSetupAction.saved);
  });

  group('partial failure contract', () {
    testWidgets('rename failure prevents capability submission', (
      tester,
    ) async {
      setupCase.renameOutcomes.add(Exception('rename failed'));
      await pumpAndOpen(tester);
      selectCapability(tester);
      await tester.pump();
      await enableAndEnterPrivateName(tester, 'Mum');
      await tapSave(tester);

      expect(setupCase.renameCalls, 1);
      expect(setupCase.answerCalls, 0);
      expect(find.text(l10n.inviteAcceptedSetupRenameError), findsOneWidget);
      expect(find.byType(InviteAcceptedSetupSheet), findsOneWidget);
    });

    testWidgets('capability retry does not repeat a successful rename', (
      tester,
    ) async {
      setupCase.answerOutcomes.add(Exception('answer failed'));
      await pumpAndOpen(tester);
      selectCapability(tester);
      await tester.pump();
      await enableAndEnterPrivateName(tester, 'Mum');
      await tapSave(tester);

      expect(setupCase.renameCalls, 1);
      expect(setupCase.answerCalls, 1);
      expect(
        find.text(l10n.inviteAcceptedSetupPartialSuccessError),
        findsOneWidget,
      );

      await tapSave(tester);

      expect(setupCase.renameCalls, 1);
      expect(setupCase.answerCalls, 2);
      expect(result?.action, InviteAcceptedSetupAction.saved);
      expect(result?.profile.contactName, 'Mum');
    });

    testWidgets('editing name again after partial success renames on retry', (
      tester,
    ) async {
      setupCase.answerOutcomes.add(Exception('answer failed'));
      await pumpAndOpen(tester);
      selectCapability(tester);
      await tester.pump();
      await enableAndEnterPrivateName(tester, 'Mum');
      await tapSave(tester);

      await tester.enterText(
        find.byKey(TestIds.key(TestIds.inviteAcceptedSetupPrivateName)),
        'Mama',
      );
      await tapSave(tester);

      expect(setupCase.renameCalls, 2);
      expect(setupCase.renamedNames, ['Mum', 'Mama']);
      expect(setupCase.answerCalls, 2);
      expect(result?.profile.contactName, 'Mama');
    });

    testWidgets('Skip after partial success keeps persisted private name', (
      tester,
    ) async {
      setupCase.answerOutcomes.add(Exception('answer failed'));
      await pumpAndOpen(tester);
      selectCapability(tester);
      await tester.pump();
      await enableAndEnterPrivateName(tester, 'Mum');
      await tapSave(tester);

      await tester.enterText(
        find.byKey(TestIds.key(TestIds.inviteAcceptedSetupPrivateName)),
        'Unsaved edit',
      );
      await tester.tap(
        find.byKey(TestIds.key(TestIds.inviteAcceptedSetupSkip)),
      );
      await tester.pumpAndSettle();

      expect(setupCase.renameCalls, 1);
      expect(setupCase.skipCalls, 1);
      expect(result?.action, InviteAcceptedSetupAction.skipped);
      expect(result?.profile.contactName, 'Mum');
    });
  });

  group('dismiss guard', () {
    Future<void> makeDirty(WidgetTester tester) async {
      selectCapability(tester);
      await tester.pump();
    }

    Future<void> expectDiscardAndConfirm(WidgetTester tester) async {
      expect(
        find.text(l10n.inviteAcceptedSetupDiscardTitle),
        findsOneWidget,
      );
      await tester.tap(find.text(l10n.inviteAcceptedSetupDiscardConfirm));
      await tester.pumpAndSettle();
      expect(find.byType(InviteAcceptedSetupSheet), findsNothing);
      expect(setupCase.answerCalls, 0);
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
        find.byKey(TestIds.key(TestIds.inviteAcceptedSetupClose)),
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
      expect(find.byType(InviteAcceptedSetupSheet), findsOneWidget);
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

    String privateNameText(WidgetTester tester) => tester
        .widget<TextFormField>(
          find.byKey(TestIds.key(TestIds.inviteAcceptedSetupPrivateName)),
        )
        .controller!
        .text;

    testWidgets('emoji name is capped at 32 code units and saves', (
      tester,
    ) async {
      await pumpAndOpen(tester);
      selectCapability(tester);
      await tester.pump();
      await enableAndEnterPrivateName(tester, typed);
      await tester.pumpAndSettle();

      expect(privateNameText(tester), fits);
      expect(find.text('31/32'), findsOneWidget);
      expect(find.text('25/32'), findsNothing);

      await tapSave(tester);

      expect(find.text(l10n.displayNameTooLong), findsNothing);
      expect(setupCase.renamedNames, [fits]);
      expect(setupCase.answerCalls, 1);
      expect(result?.action, InviteAcceptedSetupAction.saved);
    });

    testWidgets('a cap inside an emoji drops the whole emoji', (tester) async {
      await pumpAndOpen(tester);
      await enableAndEnterPrivateName(tester, '${'a' * 31}🚐');
      await tester.pumpAndSettle();

      expect(privateNameText(tester), 'a' * 31);
      expect(find.text('31/32'), findsOneWidget);
    });
  });

  for (final textScale in [1.0, 1.3]) {
    group('Russian on a 375×667 phone at text scale $textScale', () {
      const title = 'Настроить связь';
      const skipLabel = 'Пропустить';
      const saveLabel = 'Сохранить';
      final close = find.byKey(TestIds.key(TestIds.inviteAcceptedSetupClose));
      final skip = find.byKey(TestIds.key(TestIds.inviteAcceptedSetupSkip));
      final save = find.byKey(TestIds.key(TestIds.inviteAcceptedSetupSave));
      final transport = find.byKey(
        TestIds.key(TestIds.capabilityChip('transport')),
      );
      final sheet = find.byType(InviteAcceptedSetupSheet);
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
            locale: const Locale('ru'),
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
        expect(sheet, findsOneWidget);
        expect(
          MediaQuery.textScalerOf(tester.element(sheet)).scale(10),
          closeTo(10 * textScale, 0.001),
        );
        expect(tester.takeException(), isNull, reason: 'on opening the sheet');
      }

      void expectOnScreen(WidgetTester tester, Finder finder) {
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

      void expectTappableInPlace(WidgetTester tester, Finder finder) {
        expect(finder.hitTestable(), findsOneWidget);
        expectOnScreen(tester, finder);
      }

      Future<void> scrollTo(WidgetTester tester, Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        expectTappableInPlace(tester, finder);
      }

      Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'after tapping $finder');
      }

      Future<void> chooseTransport(WidgetTester tester) async {
        if (transport.evaluate().isEmpty) {
          final logistics = find.text(L10nRu().capabilityGroupLogistics);
          await scrollTo(tester, logistics);
          await tapAndSettle(tester, logistics);
        }
        await scrollTo(tester, transport);
        await tapAndSettle(tester, transport);
      }

      testWidgets('the title and footer labels are shown in full', (
        tester,
      ) async {
        await openSheet(tester);

        for (final label in [title, skipLabel, saveLabel]) {
          final text = find.descendant(of: sheet, matching: find.text(label));
          expect(text, findsOneWidget);
          expectOnScreen(tester, text);
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: text, matching: find.byType(RichText)),
          );
          expect(paragraph.didExceedMaxLines, isFalse, reason: label);
          if (!paragraph.softWrap) {
            expect(
              paragraph.getMaxIntrinsicWidth(double.infinity),
              lessThanOrEqualTo(paragraph.size.width + 0.5),
              reason: '$label is clipped at the side',
            );
          }
          expect(
            paragraph.getMaxIntrinsicHeight(paragraph.size.width),
            lessThanOrEqualTo(paragraph.size.height + 0.5),
            reason: '$label is clipped at the bottom',
          );
        }
        // A word split across lines is neither truncated nor clipped, so
        // count the lines of the one-word footer labels.
        for (final label in [skipLabel, saveLabel]) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.descendant(of: sheet, matching: find.text(label)),
              matching: find.byType(RichText),
            ),
          );
          final lineTops = paragraph
              .getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: label.length),
              )
              .map((box) => box.top)
              .toSet();
          expect(lineTops, hasLength(1), reason: '$label is split');
        }
        for (final control in [close, skip, save]) {
          expectTappableInPlace(tester, control);
        }
      });

      testWidgets('Skip is tappable without scrolling and skips the invitee', (
        tester,
      ) async {
        await openSheet(tester);
        expectTappableInPlace(tester, skip);

        await tapAndSettle(tester, skip);

        expect(setupCase.skipCalls, 1);
        expect(setupCase.answerCalls, 0);
        expect(result?.action, InviteAcceptedSetupAction.skipped);
        expect(sheet, findsNothing);
      });

      testWidgets('a chosen capability can be saved', (tester) async {
        await openSheet(tester);
        await chooseTransport(tester);
        expectTappableInPlace(tester, save);

        await tapAndSettle(tester, save);

        expect(setupCase.answers, [
          ['transport'],
        ]);
        expect(result?.action, InviteAcceptedSetupAction.saved);
        expect(sheet, findsNothing);
      });

      testWidgets('a private name can be scrolled to, entered and saved', (
        tester,
      ) async {
        await openSheet(tester);
        await chooseTransport(tester);
        final changeName = find.byKey(
          TestIds.key(TestIds.inviteAcceptedSetupChangePrivateName),
        );
        final privateName = find.byKey(
          TestIds.key(TestIds.inviteAcceptedSetupPrivateName),
        );
        await scrollTo(tester, changeName);
        expect(find.text('Изменить личное имя'), findsOneWidget);
        await tapAndSettle(tester, changeName);
        expect(find.text('Личное имя'), findsOneWidget);
        await scrollTo(tester, privateName);
        await tester.enterText(privateName, 'Мама');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'after typing a name');
        expectTappableInPlace(tester, save);

        await tapAndSettle(tester, save);

        expect(setupCase.renamedNames, ['Мама']);
        expect(setupCase.answers, [
          ['transport'],
        ]);
        expect(result?.action, InviteAcceptedSetupAction.saved);
      });

      testWidgets('Save with nothing chosen shows a reachable error', (
        tester,
      ) async {
        await openSheet(tester);
        expectTappableInPlace(tester, save);

        await tapAndSettle(tester, save);

        final error = find.text('Выберите хотя бы одну возможность.');
        expect(error, findsOneWidget);
        await scrollTo(tester, error);
        expect(tester.takeException(), isNull);
        expect(sheet, findsOneWidget);
        expect(setupCase.answerCalls, 0);
        expectTappableInPlace(tester, skip);
        expectTappableInPlace(tester, save);
      });

      testWidgets('the close button dismisses an unchanged sheet', (
        tester,
      ) async {
        await openSheet(tester);
        expectTappableInPlace(tester, close);

        await tapAndSettle(tester, close);

        expect(sheet, findsNothing);
        expect(closed, isTrue);
        expect(result, isNull);
        expect(setupCase.skipCalls, 0);
        expect(setupCase.answerCalls, 0);
      });
    });
  }
}
