@TestOn('vm')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/port/people_tags_repository_port.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/people_tags/ui/screen/people_tag_screen.dart';
import 'package:tentura/features/phantoms/data/repository/person_note_repository.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/features/phantoms/domain/port/person_note_repository_port.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_sheet.dart';
import 'package:tentura/features/phantoms/ui/widget/private_avatar_actions.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/mock_stack_router_scope.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/typography_expectations.dart';

const _id = 'PHanna0000001';
const _viewerId = 'Uviewer000001';
const _original = 'Anna';
const _renamed = 'Anna Petrova';
const _longName = 'Anna Maria Petrovna Alexandrovna';
const _sunflower = '🌻';
final _now = DateTime.utc(2026, 11, 12);

const _family = PersonTag(
  id: 'Tfamily000001',
  name: 'Family',
  glyph: 'F',
  color: 0,
  ord: 0,
);
const _friends = PersonTag(
  id: 'Tfriends00001',
  name: 'Friends',
  glyph: 'F',
  color: 1,
  ord: 1,
);
const _work = PersonTag(
  id: 'Twork00000001',
  name: 'Work',
  glyph: 'W',
  color: 2,
  ord: 2,
);
const _ownerTags = [_family, _friends, _work];

Finder get _panel => find.byType(PhantomContextPanel);
Finder get _dialog => find.byType(AlertDialog);
Finder get _nameInput =>
    find.descendant(of: _dialog, matching: find.byType(EditableText));

Finder _panelText(String label) =>
    find.descendant(of: _panel, matching: find.text(label));

Finder _dialogText(String label) =>
    find.descendant(of: _dialog, matching: find.text(label));

Finder _chip(PersonTag tag) => find.descendant(
  of: _panel,
  matching: find.widgetWithText(PersonTagChip, tag.name),
);

Finder _tagRow(PersonTag tag) =>
    find.widgetWithText(CheckboxListTile, tag.name);

L10n _strings(WidgetTester tester) => L10n.of(tester.element(_panel))!;

void main() {
  setUpAll(loadBundledBodyFont);

  for (final locale in const [Locale('en'), Locale('ru')]) {
    final language = locale.languageCode;
    final l10n = lookupL10n(locale);
    testWidgets(
      'a private tag member opens their editable person panel ($language)',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        await _withWirePanel(
          tester,
          (_) async {
            final name = find.text(_original);
            await _tap(tester, name, 'the private member of Family');
            expect(_panel, findsOneWidget);
            expect(_panelText(_original), findsOneWidget);
            expect(_panelText(l10n.renameContactMenuItem), findsOneWidget);
            expect(_panelText(l10n.personNoteLabel), findsOneWidget);
          },
          locale: locale,
          assigned: [_family],
          startOnTag: true,
        );
      },
    );

    testWidgets(
      'a private tag member row shows the Field status and avatar ($language)',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        await _withWirePanel(
          tester,
          (_) async {
            final row = find.ancestor(
              of: find.text(_original),
              matching: find.byWidgetPredicate(
                (widget) => widget is ListTile || widget is TenturaListRow,
              ),
            );
            expect(row, findsOneWidget);
            expect(
              find.descendant(
                of: row,
                matching: find.text(l10n.constellationPhantomStatus),
              ),
              findsOneWidget,
            );
            expect(
              find.descendant(of: row, matching: find.text(_sunflower)),
              findsOneWidget,
            );
          },
          locale: locale,
          assigned: [_family],
          startOnTag: true,
        );
      },
    );

    testWidgets(
      'a private tag member can be removed from the tag page ($language)',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        await _withWirePanel(
          tester,
          (sent) async {
            final name = find.text(_original);
            expect(name, findsOneWidget);
            final count = find.byKey(const Key('people-tag-count'));
            expect(tester.widget<Text>(count).data, '1');
            await _tap(
              tester,
              find.byTooltip(l10n.peopleTagsRemovePerson(_original)),
              'Remove $_original from Family',
            );
            _expectFamilyMembershipWrite(sent, 'remove');
            expect(name, findsNothing);
            expect(tester.widget<Text>(count).data, '0');
            expect(find.text(_family.name), findsOneWidget);
            expect(_variablesOf(sent, 'PhantomDelete'), isEmpty);
          },
          locale: locale,
          assigned: [_family],
          startOnTag: true,
        );
      },
    );
  }

  testWidgets('choosing a placeholder emoji saves it and refreshes the panel', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await _withWirePanel(tester, (sent) async {
      await _openAvatarMenu(tester);
      expect(find.text('Add photo'), findsOneWidget);
      await _tap(tester, find.text('Choose emoji'), 'Choose emoji');
      const emoji = '😀';
      await _tap(tester, find.text(emoji), 'an emoji in the picker');

      expect(_variablesOf(sent, 'PhantomUpdate'), [
        {'id': _id, 'name': _original, 'emoji': emoji},
      ]);
      expect(_panelText(emoji), findsOneWidget);
      expect(_panelText(_sunflower), findsNothing);
    });
  });

  testWidgets('removing a placeholder emoji clears it on a Russian phone', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = kPhoneSurface;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await _withWirePanel(tester, locale: const Locale('ru'), (sent) async {
      expect(_panelText(_sunflower), findsOneWidget);
      await _openAvatarMenu(tester);
      expect(find.text('Выбрать эмодзи'), findsOneWidget);
      final remove = find.text('Удалить эмодзи');
      await _tap(tester, remove, 'Удалить эмодзи');

      final update = _variablesOf(sent, 'PhantomUpdate').single;
      expect(update['id'], _id);
      expect(update['name'], _original);
      expect(update['emoji'], isNull);
      expect(_panelText(_sunflower), findsNothing);
      await _openAvatarMenu(tester);
      expect(remove, findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('only the editable person panel offers Rename', (tester) async {
    await _mountPanel(tester, summary: true);
    expect(_panelText(_original), findsOneWidget);
    expect(_panelText('Rename'), findsNothing);

    await _mountPanel(tester);
    expect(_panelText('Not on Tentura yet'), findsOneWidget);
    expect(
      _panelText('Rename'),
      findsOneWidget,
      reason: 'The owner can rename this person.',
    );
  });

  for (final (emoji, description) in [
    (_sunflower, 'preserves the existing emoji'),
    (null, 'keeps the emoji unset'),
  ]) {
    testWidgets('saving a private name refreshes the header and $description', (
      tester,
    ) async {
      final fixture = await _mountPanel(tester, emoji: emoji);

      await _openRename(tester);
      expect(
        tester.widget<EditableText>(_nameInput).controller.text,
        _original,
      );
      await _saveName(tester, _renamed);

      expect(fixture.people.updates, [(id: _id, name: _renamed, emoji: emoji)]);
      expect(_dialog, findsNothing);
      expect(_panelText(_renamed), findsOneWidget);
      expect(_panelText(_original), findsNothing);
    });
  }

  for (final (name, description) in [
    ('', 'an empty name'),
    ('   ', 'a whitespace-only name'),
    ('  A ', 'a name shorter than three characters after trimming'),
  ]) {
    testWidgets('Save shows a field error for $description', (tester) async {
      final fixture = await _mountPanel(tester);

      await _openRename(tester);
      await _saveName(tester, name);

      _expectNameError(tester, _strings(tester).displayNameTooShort);
      expect(fixture.people.updates, isEmpty);
    });
  }

  testWidgets('Save rejects a 33-character private name with a field error', (
    tester,
  ) async {
    final fixture = await _mountPanel(tester);

    await _openRename(tester);
    await _saveName(tester, '${_longName}a');

    _expectNameError(tester, _strings(tester).displayNameTooLong);
    expect(fixture.people.updates, isEmpty);
    expect(_panelText(_original), findsOneWidget);
  });

  testWidgets('Save trims surrounding whitespace from a valid private name', (
    tester,
  ) async {
    final fixture = await _mountPanel(tester);

    await _openRename(tester);
    await _saveName(tester, '  $_renamed  ');

    expect(fixture.people.updates, [(id: _id, name: _renamed, emoji: null)]);
    expect(_panelText(_renamed), findsOneWidget);
  });

  testWidgets('Cancel discards edits and keeps the original private name', (
    tester,
  ) async {
    final fixture = await _mountPanel(tester);

    await _openRename(tester);
    await tester.enterText(_nameInput, _renamed);
    await _tap(tester, _dialogText('Cancel'), 'Cancel in the rename dialog');

    expect(_dialog, findsNothing);
    expect(fixture.people.updates, isEmpty);
    expect(_panelText(_original), findsOneWidget);
    expect(_panelText(_renamed), findsNothing);
  });

  testWidgets(
    'a failed rename shows a generic error and restores panel actions',
    (
      tester,
    ) async {
      final fixture = await _mountPanel(tester);
      fixture.people.rejectUpdate = true;

      await _openRename(tester);
      await _saveName(tester, _renamed);

      expect(fixture.people.updates, [(id: _id, name: _renamed, emoji: null)]);
      final l10n = _strings(tester);
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.text(l10n.errorGenericAction, findRichText: true),
        ),
        findsOneWidget,
      );
      expect(_panelText(_original), findsOneWidget);
      expect(_panelText(_renamed), findsNothing);
      final snackBar = find.byType(SnackBar);
      await _tap(
        tester,
        find.descendant(
          of: snackBar,
          matching: find.byTooltip(
            MaterialLocalizations.of(
              tester.element(snackBar),
            ).closeButtonTooltip,
          ),
        ),
        'dismiss the error snackbar',
      );
      await _tap(
        tester,
        _panelText(l10n.personPanelLinkExisting),
        'the restored link action',
      );
      expect(find.text(l10n.personPanelPickExisting), findsOneWidget);
    },
  );

  testWidgets(
    'an untagged person can be added to Family when the tag sheet closes',
    (
      tester,
    ) async {
      final fixture = await _mountPanel(tester);
      expect(_chip(_family), findsNothing);

      await _openTags(tester);
      for (final tag in _ownerTags) {
        expect(tester.widget<CheckboxListTile>(_tagRow(tag)).value, isFalse);
      }
      await _chooseFamily(tester);
      expect(fixture.tags.batches, isEmpty);
      await _closeTags(tester);

      expect(fixture.tags.batches, [
        [(tagId: _family.id, personId: _id, add: true)],
      ]);
      expect(_chip(_family), findsOneWidget);
    },
  );

  testWidgets('the tag sheet checks the current person’s tags', (tester) async {
    await _mountPanel(tester, assigned: [_friends]);

    await _openTags(tester);

    expect(tester.widget<CheckboxListTile>(_tagRow(_friends)).value, isTrue);
    expect(tester.widget<CheckboxListTile>(_tagRow(_family)).value, isFalse);
    expect(tester.widget<CheckboxListTile>(_tagRow(_work)).value, isFalse);
  });

  testWidgets('removing a tag hides its chip and offers Undo', (tester) async {
    final fixture = await _mountPanel(tester, assigned: [_family]);
    await _removeFamily(tester);

    expect(fixture.tags.batches, [
      [(tagId: _family.id, personId: _id, add: false)],
    ]);
    expect(_chip(_family), findsNothing);
    final undo = find.descendant(
      of: find.byType(SnackBar),
      matching: find.text(_strings(tester).peopleTagsUndo),
    );
    await _tap(tester, undo, 'Undo on the tag removal snackbar');
    expect(fixture.tags.batches, [
      [(tagId: _family.id, personId: _id, add: false)],
      [(tagId: _family.id, personId: _id, add: true)],
    ]);
    expect(_chip(_family), findsOneWidget);
  });

  for (final (locale, renameLabel, tagLabel) in [
    (const Locale('en'), 'Rename', '+ Tag'),
    (const Locale('ru'), 'Переименовать', '+ Тег'),
  ]) {
    testWidgets(
      'Rename opens a localized dialog at 375×667 in ${locale.languageCode}',
      (
        tester,
      ) async {
        await _withFullPhoneSheet(tester, locale, () async {
          if (locale.languageCode == 'ru') {
            expect(_panelText('Rename'), findsNothing);
          }
          expect(
            _panelText(renameLabel),
            findsOneWidget,
            reason: 'The person panel shows the localized Rename action.',
          );
          await _openRename(tester, label: renameLabel);

          if (locale.languageCode == 'ru') {
            final dialog = tester.widget<AlertDialog>(_dialog);
            expect(dialog.title, isA<Text>());
            expect(
              (dialog.title! as Text).data,
              matches(RegExp('Переимен|Изменить имя')),
            );
            final label = find.descendant(
              of: find.byWidget(dialog.content!),
              matching: find.textContaining(RegExp('[Ии]мя')),
            );
            expect(label, findsWidgets);
            expect(_dialogText('Отмена'), findsOneWidget);
            expect(_dialogText('Сохранить'), findsOneWidget);
            expect(_dialogText('Cancel'), findsNothing);
            expect(_dialogText('Save'), findsNothing);
            expect(_dialogText('Rename contact'), findsNothing);
            expect(_dialogText('Private name for this person'), findsNothing);
          }
          expect(tester.takeException(), isNull);
        });
      },
    );

    testWidgets('the tag picker opens at 375×667 in ${locale.languageCode}', (
      tester,
    ) async {
      await _withFullPhoneSheet(tester, locale, () async {
        if (locale.languageCode == 'ru') {
          expect(_panelText('+ Tag'), findsNothing);
        }
        expect(
          _panelText(tagLabel),
          findsOneWidget,
          reason: 'The person panel shows the localized Add Tag action.',
        );
        await _openTags(tester, label: tagLabel);

        expect(_tagRow(_family), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });
  }

  for (final (emoji, description) in [
    (_sunflower, 'preserving its emoji'),
    (null, 'leaving its emoji unset'),
  ]) {
    testWidgets(
      'renaming through the person sheet writes the id and name to GraphQL while $description',
      (tester) async {
        await _withWirePanel(tester, (sent) async {
          expect(
            _panelText(_sunflower),
            emoji == null ? findsNothing : findsOneWidget,
          );
          await _openRename(tester);
          expect(find.byType(TenturaTextPromptDialog<String>), findsOneWidget);
          await _saveName(tester, _renamed);

          final writes = _variablesOf(sent, 'PhantomUpdate');
          expect(writes, hasLength(1));
          expect(writes.single['id'], _id);
          expect(writes.single['name'], _renamed);
          // With no GraphQL default, omitted and explicit null have the same value.
          expect(writes.single['emoji'], emoji);
          expect(_panelText(_renamed), findsOneWidget);
        }, emoji: emoji);
      },
    );
  }

  testWidgets(
    'adding a tag through the person sheet writes the placeholder membership to GraphQL',
    (
      tester,
    ) async {
      await _withWirePanel(tester, (sent) async {
        await _openTags(tester);
        expect(
          tester.widget<CheckboxListTile>(_tagRow(_family)).value,
          isFalse,
        );
        await _chooseFamily(tester);
        expect(_variablesOf(sent, 'PersonTagMembersApply'), isEmpty);
        await _closeTags(tester);

        _expectFamilyMembershipWrite(sent, 'add');
        expect(_chip(_family), findsOneWidget);
      });
    },
  );

  testWidgets(
    'removing a tag from the person sheet deletes the placeholder membership through GraphQL',
    (tester) async {
      await _withWirePanel(tester, (sent) async {
        await _removeFamily(tester);

        _expectFamilyMembershipWrite(sent, 'remove');
        expect(_chip(_family), findsNothing);
      }, assigned: [_family]);
    },
  );
}

Future<void> _openAvatarMenu(WidgetTester tester) async {
  final actions = find.descendant(
    of: _panel,
    matching: find.byType(PrivateAvatarActions),
  );
  expect(actions, findsOneWidget);
  await _tap(
    tester,
    find.descendant(
      of: actions,
      matching: find.byTooltip(_strings(tester).personCreateAvatar),
    ),
    'the avatar menu on the person panel',
  );
}

Future<void> _openRename(WidgetTester tester, {String label = 'Rename'}) async {
  await _tap(
    tester,
    _panelText(label),
    'the $label action on the person panel',
  );
  expect(_nameInput, findsOneWidget);
}

Future<void> _saveName(WidgetTester tester, String name) async {
  await tester.enterText(_nameInput, name);
  await _tap(tester, _dialogText('Save'), 'Save in the rename dialog');
}

void _expectNameError(WidgetTester tester, String message) {
  final error = _dialogText(message);
  expect(_nameInput, findsOneWidget);
  expect(error, findsOneWidget);
  expect(
    tester.getTopLeft(error).dy,
    greaterThanOrEqualTo(tester.getBottomLeft(_nameInput).dy),
  );
}

Future<void> _openTags(WidgetTester tester, {String? label}) async {
  final l10n = _strings(tester);
  await _tap(
    tester,
    _panelText(label ?? l10n.constellationTagRowAdd),
    'the Add Tag action on the person panel',
  );
  expect(find.text(l10n.peopleTagsAddToTag), findsOneWidget);
}

Future<void> _chooseFamily(WidgetTester tester) async {
  await _tap(tester, _tagRow(_family), 'the Family checkbox');
  expect(tester.widget<CheckboxListTile>(_tagRow(_family)).value, isTrue);
}

Future<void> _closeTags(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(_tagRow(_family), findsNothing);
}

Future<void> _removeFamily(WidgetTester tester) async {
  expect(_chip(_family), findsOneWidget);
  await _tap(
    tester,
    find.descendant(of: _chip(_family), matching: find.byIcon(Icons.close)),
    'the remove control on the Family chip',
  );
}

Future<void> _tap(
  WidgetTester tester,
  Finder control,
  String description,
) async {
  expect(control, findsOneWidget, reason: 'Expected $description.');
  await tester.ensureVisible(control);
  await tester.pumpAndSettle();
  expect(
    control.hitTestable(),
    findsOneWidget,
    reason: 'Expected $description to be reachable.',
  );
  await tester.tap(control);
  await tester.pumpAndSettle();
}

Future<void> _withFullPhoneSheet(
  WidgetTester tester,
  Locale locale,
  Future<void> Function() exercise,
) async {
  await usePhoneSurface(tester);
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = kPhoneSurface;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await _withWirePanel(
    tester,
    (_) async {
      expect(MediaQuery.sizeOf(tester.element(_panel)), kPhoneSurface);
      expect(
        find.ancestor(of: _panel, matching: find.byType(BottomSheet)),
        findsOneWidget,
      );
      for (final tag in _ownerTags) {
        expect(_chip(tag), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await exercise();
    },
    locale: locale,
    name: _longName,
    assigned: _ownerTags,
  );
}

Future<({_Phantoms people, _Tags tags})> _mountPanel(
  WidgetTester tester, {
  bool summary = false,
  String? emoji,
  List<PersonTag> assigned = const [],
}) async {
  final people = _Phantoms(_original);
  final tags = _Tags(assigned);
  final peopleTags = summary ? null : await _registerRepositories(people, tags);
  if (!summary) {
    GetIt.I.registerSingleton<PersonNoteRepositoryPort>(_PrivateNotes());
  }
  final person = Phantom(
    id: _id,
    displayName: _original,
    hasPrivateAvatar: false,
    ownTagIds: assigned.map((tag) => tag.id).toList(),
    inviteState: PhantomInviteState.none,
    createdAt: _now,
    emoji: emoji,
  );
  var current = person;
  await tester.pumpWidget(
    _app(
      body: summary
          ? PhantomContextPanel.summary(
              displayName: _original,
              status: 'Not on Tentura yet',
              onClose: () {},
            )
          : StatefulBuilder(
              builder: (_, refresh) => PhantomContextPanel(
                person: current,
                tags: [
                  for (final tag in _ownerTags)
                    if (current.ownTagIds.contains(tag.id)) tag,
                ],
                nowUtc: _now,
                linkCandidates: () => [],
                onChanged: () async => refresh(() {
                  current = person.copyWith(
                    displayName: people.savedName,
                    ownTagIds: peopleTags!.tagsOfPerson(_id).toList(),
                  );
                }),
                onClose: () {},
              ),
            ),
    ),
  );
  await tester.pumpAndSettle();
  return (people: people, tags: tags);
}

Widget _app({required Widget body, Locale locale = const Locale('en')}) =>
    MaterialApp(
      theme: TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(child: Scaffold(body: body)),
    );

Future<PeopleTagsCase> _registerRepositories(
  PhantomRepositoryPort people,
  PeopleTagsRepositoryPort tags,
) async {
  final realtime = buildTestRealtimeSync();
  final logger = Logger('PlaceholderPanelTest');
  final peopleTags = PeopleTagsCase(
    tags,
    realtime.case_,
    env: const Env(),
    logger: logger,
  );
  GetIt.I.pushNewScope(
    init: (scope) => scope
      ..registerSingleton<Logger>(logger)
      ..registerSingleton<PhantomRepositoryPort>(people)
      ..registerSingleton<PeopleTagsCase>(peopleTags),
  );
  addTearDown(() async {
    await GetIt.I.popScope();
    await peopleTags.dispose();
    await realtime.port.dispose();
  });
  await peopleTags.load();
  return peopleTags;
}

final class _Phantoms implements PhantomRepositoryPort {
  _Phantoms(this.savedName);

  String savedName;
  bool rejectUpdate = false;
  final updates = <({String id, String name, String? emoji})>[];

  @override
  Future<void> update({
    required String id,
    required String name,
    String? emoji,
  }) async {
    updates.add((id: id, name: name, emoji: emoji));
    if (rejectUpdate) throw Exception('Rename refused');
    savedName = name;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _PrivateNotes implements PersonNoteRepositoryPort {
  @override
  Future<List<PersonNoteSection>> read(PersonNoteSubject subject) async => [
    (body: 'Met at the market', mergedFrom: null),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Tags implements PeopleTagsRepositoryPort {
  _Tags(List<PersonTag> assigned)
    : _assigned = assigned.map((tag) => tag.id).toSet();

  final Set<String> _assigned;
  final batches = <List<({String tagId, String personId, bool add})>>[];

  @override
  Future<List<PersonTag>> personTags() async => _ownerTags;

  @override
  Future<List<PersonTagMembers>> personTagMemberships() async => [
    for (final id in _assigned) PersonTagMembers(tagId: id, personIds: [_id]),
  ];

  @override
  Future<void> personTagMembersApply({
    required List<PersonTagMemberOp> ops,
    required String clientOpId,
  }) async {
    batches.add([
      for (final op in ops)
        (tagId: op.tagId, personId: op.personId, add: op.add),
    ]);
    for (final op in ops) {
      if (op.personId != _id) continue;
      if (op.add) {
        _assigned.add(op.tagId);
      } else {
        _assigned.remove(op.tagId);
      }
    }
  }

  @override
  Future<PersonTagsOf> personTagsOf(String personId) async =>
      PersonTagsOf(own: personId == _id ? _assigned.toList() : [], auto: []);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

List<Map<String, dynamic>> _variablesOf(
  List<WireSent> sent,
  String operation,
) => [
  for (final request in sent)
    if (request.operationName == operation) request.variables,
];

void _expectFamilyMembershipWrite(List<WireSent> sent, String operation) {
  final batches = _variablesOf(sent, 'PersonTagMembersApply');
  expect(batches, hasLength(1));
  expect(batches.single['ops'], [
    allOf(
      containsPair('tagId', _family.id),
      containsPair('personId', _id),
      containsPair('op', operation),
    ),
  ]);
}

Future<void> _withWirePanel(
  WidgetTester tester,
  Future<void> Function(List<WireSent> sent) exercise, {
  Locale locale = const Locale('en'),
  String name = _original,
  List<PersonTag> assigned = const [],
  String? emoji = _sunflower,
  bool startOnTag = false,
}) async {
  if (startOnTag) {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = kPhoneSurface;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
  }
  final sent = <WireSent>[];
  final server = _PlaceholderWire(name, assigned, emoji);
  await withRemoteWire(
    const {},
    sent,
    responseFor: server.respond,
    (remote) async {
      await _registerRepositories(
        PhantomRepository(remote),
        PeopleTagsRepository(remote),
      );
      final fixture = ConstellationStoreFixture(
        ConstellationRepository(remote),
        accountId: _viewerId,
        now: () => _now,
      );
      GetIt.I
        ..registerSingleton<ConstellationFieldStoreCase>(fixture.store)
        ..registerSingleton<PersonNoteRepositoryPort>(
          PersonNoteRepository(remote),
        );
      await tester.pumpWidget(
        _app(
          locale: locale,
          body: startOnTag
              ? wrapWithMockStackRouter(PeopleTagScreen(tagId: _family.id))
              : Builder(
                  builder: (context) => Center(
                    child: TextButton(
                      onPressed: () => unawaited(
                        showPhantomContextSheet(
                          context,
                          id: _id,
                          displayName: name,
                        ),
                      ),
                      child: const Text('Open person'),
                    ),
                  ),
                ),
        ),
      );
      try {
        if (startOnTag) {
          await tester.pumpAndSettle();
          expect(
            find.text(name),
            findsOneWidget,
            reason: 'The Field response supplies the private tag member.',
          );
          await exercise(sent);
          return;
        }
        await _tap(tester, find.text('Open person'), 'the person sheet opener');
        final l10n = _strings(tester);
        expect(_panelText(l10n.constellationPhantomStatus), findsOneWidget);
        expect(
          _panelText(l10n.personCreateCopyInvite),
          findsOneWidget,
          reason: 'The Field response must open the editable panel.',
        );
        expect(_panelText(name), findsOneWidget);
        expect(_panelText(l10n.personNoteLabel), findsOneWidget);
        await exercise(sent);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );
}

final class _PlaceholderWire {
  _PlaceholderWire(this._name, List<PersonTag> assigned, this._emoji)
    : _assigned = assigned.map((tag) => tag.id).toSet();

  String _name;
  String? _emoji;
  final Set<String> _assigned;

  Future<Map<String, dynamic>> respond(WireSent request) async {
    switch (request.operationName) {
      case 'ConstellationFieldFetch':
        return constellationFieldWire(
          now: _now,
          viewerId: _viewerId,
          phantoms: [
            constellationPhantomWire(
              _id,
              _name,
              now: _now,
              tags: _assigned.toList(),
            )..['emoji'] = _emoji,
          ],
        );
      case 'PersonTags':
        return {
          '__typename': 'query_root',
          'personTags': [
            for (final tag in _ownerTags)
              {
                '__typename': 'v2_PersonTag',
                'id': tag.id,
                'name': tag.name,
                'glyph': tag.glyph,
                'color': tag.color,
                'ord': tag.ord,
                'count': _assigned.contains(tag.id) ? 1 : 0,
                'countOffField': 0,
              },
          ],
        };
      case 'PersonTagMemberships':
        return {
          '__typename': 'query_root',
          'personTagMemberships': [
            for (final tagId in _assigned)
              {
                '__typename': 'v2_PersonTagMembers',
                'tagId': tagId,
                'personIds': [_id],
                'inherited': <Object>[],
              },
          ],
        };
      case 'PersonTagsOf':
        return {
          '__typename': 'query_root',
          'personTagsOf': {
            '__typename': 'v2_PersonTagsOf',
            'own': _assigned.toList(),
            'auto': <Object>[],
          },
        };
      case 'PersonNote':
        return {
          '__typename': 'query_root',
          'personNote': [
            {
              '__typename': 'PersonNoteSection',
              'body': 'Met at the market',
              'subjectPhantomId': null,
              'phantomName': null,
            },
          ],
        };
      case 'PhantomUpdate':
        if (request.variables['id'] == _id) {
          _name = request.variables['name']! as String;
          _emoji = switch (request.variables['emoji']) {
            final String emoji => emoji,
            _ => null,
          };
        }
        return {'__typename': 'mutation_root', 'phantomUpdate': true};
      case 'PersonTagMembersApply':
        final ops = (request.variables['ops']! as List)
            .cast<Map<String, dynamic>>();
        for (final op in ops) {
          if (op['personId'] != _id) continue;
          final tagId = op['tagId']! as String;
          switch (op['op']) {
            case 'add':
              _assigned.add(tagId);
            case 'remove':
              _assigned.remove(tagId);
          }
        }
        return {'__typename': 'mutation_root', 'personTagMembersApply': true};
    }
    throw StateError('Unexpected operation ${request.operationName}');
  }
}
