import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/profile_view/ui/dialog/rename_contact_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/typography_expectations.dart';
import '../auth/auth_test_helpers.dart';
import '../contacts/contacts_case_test.dart' show FakeContactsRepository;

const _person = Profile(id: 'Ucarol', displayName: 'Carol', handle: 'carol');
const _renamed = Profile(
  id: 'Ucarol',
  displayName: 'Carol',
  contactName: 'Coach Carol',
  handle: 'carol',
);
const _openLabel = 'Open rename';
final _dialog = find.byType(AlertDialog);
final _field = find.byType(EditableText);
// Resolve by runtime type so the baseline runs before the component is exported.
final _sharedPrompt = find.byWidgetPredicate(
  (widget) => widget.runtimeType.toString().startsWith(
    'TenturaTextPromptDialog<',
  ),
  description: 'the shared text prompt for the bool rename result',
);

Future<Completer<bool?>> _open(
  WidgetTester tester,
  Profile profile,
  Locale locale,
) async {
  final result = Completer<bool?>();
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            onPressed: () => unawaited(
              RenameContactDialog.show(
                context,
                profile: profile,
              ).then(result.complete),
            ),
            child: const Text(_openLabel),
          ),
        ),
      ),
    ),
  );
  await _tap(tester, _openLabel);
  return result;
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Finder _dialogText(String text) => find.descendant(
  of: _dialog,
  matching: find.text(text, findRichText: true),
);

bool _actionEnabled(WidgetTester tester, String label) =>
    tester
        .widget<ButtonStyleButton>(
          find.ancestor(
            of: _dialogText(label),
            matching: find.bySubtype<ButtonStyleButton>(),
          ),
        )
        .onPressed !=
    null;

String _fieldValue(WidgetTester tester) =>
    tester.widget<EditableText>(_field).controller.text;

void main() {
  late _ContactsRepository repository;

  setUp(() {
    repository = _ContactsRepository();
    final logger = Logger('rename-contact-test');
    final store = ContactNameStore();
    final realtime = buildTestRealtimeSync();
    final contacts = ContactsCase(
      repository,
      buildTestAuthCase(EmptyAuthLocal(), EmptyAuthRemote()),
      store,
      realtime.case_,
      env: const Env(),
      logger: logger,
    );
    GetIt.I
      ..registerSingleton<Logger>(logger)
      ..registerSingleton<ContactsCase>(contacts);
    addTearDown(() async {
      await GetIt.I.unregister<ContactsCase>();
      await GetIt.I.unregister<Logger>();
      await contacts.dispose();
      await realtime.port.dispose();
      await store.dispose();
    });
  });

  testWidgets('rename uses a shared prompt for Save, Reset and Cancel', (
    tester,
  ) async {
    const locale = Locale('en');
    final copy = lookupL10n(locale);
    final saved = await _open(tester, _person, locale);
    final usesSharedPrompt = _sharedPrompt.evaluate().length == 1;
    expect(_fieldValue(tester), 'Carol');
    for (final text in [
      copy.renameContactTitle,
      '${copy.renameContactOriginalName('Carol')} @carol',
      copy.renameContactFieldLabel,
      copy.renameContactHelper,
      copy.buttonSave,
      copy.buttonCancel,
    ]) {
      expect(_dialogText(text), findsOneWidget);
    }
    expect(_dialogText(copy.renameContactReset), findsNothing);

    await tester.enterText(_field, '  Coach Carol  ');
    final inputAction = tester.widget<EditableText>(_field).textInputAction;
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(_dialog, findsNothing);
    expect(saved.isCompleted, isTrue);
    expect(await saved.future, isTrue);
    expect(repository.renames, [(subjectId: _person.id, name: 'Coach Carol')]);

    final reset = await _open(tester, _renamed.copyWith(handle: ''), locale);
    expect(_fieldValue(tester), 'Coach Carol');
    expect(
      _dialogText(copy.renameContactOriginalName('Carol')),
      findsOneWidget,
    );
    await _tap(tester, copy.renameContactReset);
    expect(_dialog, findsNothing);
    expect(reset.isCompleted, isTrue);
    expect(await reset.future, isTrue);
    expect(repository.lastDeleteContactSubjectId, _person.id);

    final cancelled = await _open(tester, _person, locale);
    await _tap(tester, copy.buttonCancel);
    expect(_dialog, findsNothing);
    expect(cancelled.isCompleted, isTrue);
    expect(await cancelled.future, isNot(true));
    expect(repository.renames, hasLength(1));
    expect(
      (usesSharedPrompt, inputAction),
      (true, TextInputAction.done),
      reason: 'Rename uses the shared prompt with a single-line Done action.',
    );
  });

  testWidgets('a failed rename on a small phone can be retried in place', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(kPhoneSurface);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(loadBundledBodyFont);
    const locale = Locale('ru');
    final copy = lookupL10n(locale);
    final result = await _open(tester, _renamed, locale);
    final usesSharedPrompt = _sharedPrompt.evaluate().length == 1;

    await tester.enterText(_field, '😀');
    await tester.pumpAndSettle();
    expect(_dialogText('2/$kTitleMaxLength'), findsOneWidget);

    // DSC-28 counts UTF-16 code units, not the Post composer's graphemes.
    await tester.enterText(_field, 'Имя');
    await tester.pumpAndSettle();
    expect(_dialogText('3/$kTitleMaxLength'), findsOneWidget);
    await tester.enterText(_field, 'Имя😀');
    await tester.pumpAndSettle();
    expect(_fieldValue(tester), 'Имя😀');
    expect(_dialogText('5/$kTitleMaxLength'), findsOneWidget);
    expect(_dialogText('4/$kTitleMaxLength'), findsNothing);
    await tester.enterText(_field, 'а' * (kTitleMaxLength + 2));
    await tester.pumpAndSettle();
    expect(_fieldValue(tester), 'а' * kTitleMaxLength);
    expect(_dialogText('$kTitleMaxLength/$kTitleMaxLength'), findsOneWidget);

    await tester.binding.setSurfaceSize(const Size(320, 667));
    await tester.pumpAndSettle();
    await tester.enterText(_field, ' ');
    await _tap(tester, copy.buttonSave);
    final error = _dialogText(copy.displayNameTooShort);
    expect(error, findsOneWidget);
    expect(repository.renames, isEmpty);
    final decorator = tester.widget<InputDecorator>(
      find.byType(InputDecorator),
    );
    expect(decorator.decoration.errorMaxLines, 3);
    final paragraph = tester.renderObject<RenderParagraph>(error);
    final lines = paragraph.getBoxesForSelection(
      TextSelection(
        baseOffset: 0,
        extentOffset: copy.displayNameTooShort.length,
      ),
    );
    expect(lines.map((box) => box.top).toSet().length, greaterThan(1));
    final showsFullValidatorMessage = !paragraph.didExceedMaxLines;
    expect(tester.takeException(), isNull);
    await tester.binding.setSurfaceSize(kPhoneSurface);

    await tester.enterText(_field, '  Каролина  ');
    final pending = repository.pending = Completer<void>();
    final save = _dialogText(copy.buttonSave);
    await tester.tap(save);
    await tester.pump();
    final labels = [
      copy.buttonSave,
      copy.buttonCancel,
      copy.renameContactReset,
    ];
    for (final label in labels) {
      expect(_actionEnabled(tester, label), isFalse, reason: label);
    }
    await tester.tap(save);
    await tester.pump();
    expect(repository.renames, hasLength(1));

    const failure = ConnectionUplinkException();
    repository.pending = null;
    pending.completeError(failure);
    await tester.pumpAndSettle();
    expect(_dialog, findsOneWidget);
    expect(result.isCompleted, isFalse);
    expect(_fieldValue(tester), '  Каролина  ');
    for (final label in labels) {
      expect(_actionEnabled(tester, label), isTrue, reason: label);
    }
    final hasInlineError = _dialogText(failure.toRu).evaluate().isNotEmpty;
    expect(tester.takeException(), isNull);

    await _tap(tester, copy.buttonSave);
    expect(_dialog, findsNothing);
    expect(result.isCompleted, isTrue);
    expect(await result.future, isTrue);
    expect(
      repository.renames,
      List.filled(2, (subjectId: _person.id, name: 'Каролина')),
    );
    expect(
      (usesSharedPrompt, showsFullValidatorMessage, hasInlineError),
      (true, true, true),
      reason: 'The shared prompt wraps the validator and shows the save error.',
    );
  });

  testWidgets('a failed rename displays the text of an unlocalized error', (
    tester,
  ) async {
    const locale = Locale('en');
    final copy = lookupL10n(locale);
    final failure = StateError('The contact could not be saved.');
    repository.setContactError = failure;
    final result = await _open(tester, _person, locale);
    await _tap(tester, copy.buttonSave);
    expect(result.isCompleted, isFalse);
    expect(
      (
        _sharedPrompt.evaluate().length,
        _dialogText(failure.toString()).evaluate().length,
      ),
      (1, 1),
      reason: 'The shared prompt displays the unlocalized save error.',
    );
  });
}

class _ContactsRepository extends FakeContactsRepository {
  final renames = <({String subjectId, String name})>[];
  Completer<void>? pending;

  @override
  Future<void> setContact({
    required String subjectId,
    required String contactName,
  }) async {
    renames.add((subjectId: subjectId, name: contactName));
    await pending?.future;
    await super.setContact(subjectId: subjectId, contactName: contactName);
  }
}
