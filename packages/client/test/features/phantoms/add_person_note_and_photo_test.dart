@Tags(['add-person-lifecycle'])
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:image/image.dart' as img;
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/phantoms/data/repository/person_note_repository.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';
import 'package:tentura/features/phantoms/domain/port/person_note_repository_port.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_create_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../../integration_test/support/add_person_sheet_controls.dart';
import '../../support/add_person_ownership.dart';
import '../../support/phone_surface.dart';
import '../../support/test_realtime_sync.dart';
import 'fixtures/private_avatar_wire.dart';
import '../../support/typography_expectations.dart';

const _noteBody = 'met at climbing';
const _openLabel = 'Open Add person';
const _draftEmoji = '😀';
const _ru = Locale('ru');
const _ruSubtitle =
    'Он появится на вашей карте. Пригласить можно будет следующим шагом.';
final _save = addPersonAction('en');
final _added = personAddedHeading('en', 'Anna');
final _title = find.text('New person');
final _retry = find.text('Retry');
Finder _warning(String subject) => find.textContaining(
  RegExp(
    '$subject.*(?:not|couldn.t).*sav|(?:not|couldn.t).*sav.*$subject',
    caseSensitive: false,
  ),
  findRichText: true,
);

void main() {
  setUpAll(loadBundledBodyFont);
  group('New person form', () {
    testWidgets('one avatar button beside Name offers emoji and photo', (
      tester,
    ) async {
      expectAddPersonOwnership();
      SharedPreferences.setMockInitialValues({});
      await _withSheet(tester, _SheetServer(), (_) async {
        final name = _noteField('Name');
        final avatar = _singleAvatarTarget(tester);
        expect(name, findsOneWidget);
        expect(avatar.right, lessThanOrEqualTo(tester.getRect(name).left));
        expect(avatar.center.dy, closeTo(tester.getCenter(name).dy, 4));
        expect(_avatarFallback.hitTestable(), findsOneWidget);
        expect(_draftEmojiText, findsNothing);
        expect(_emojiAction, findsNothing);
        expect(_photoAction, findsNothing);

        await _tapAvatar(tester, avatar);
        expect(_emojiAction.hitTestable(), findsOneWidget);
        expect(_photoAction.hitTestable(), findsOneWidget);
        expect(_removeAvatarAction, findsNothing);

        await _chooseDraftEmoji(tester);
        _expectSingleAvatarTarget(tester, _draftEmojiText);
        expect(_avatarFallback, findsNothing);
        expect(_draftEmojiText.hitTestable(), findsOneWidget);
        expect(
          tester.getRect(_draftEmojiText).right,
          lessThan(tester.getRect(name).left),
        );
        await _tap(tester, _draftEmojiText);
        expect(_removeAvatarAction.hitTestable(), findsOneWidget);
      });
    });

    testWidgets('a picked photo replaces the emoji and remove clears both', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final server = _SheetServer();
      final photo = Uint8List.fromList(server.wire.pickedBytes);
      final photoPreview = _draftPhoto(photo);
      await _withSheet(tester, server, (_) async {
        final empty = _singleAvatarTarget(tester);
        await _tapAvatar(tester, empty);
        await _chooseDraftEmoji(tester);
        _expectSingleAvatarTarget(tester, _draftEmojiText);
        await _tap(tester, _draftEmojiText);
        await _tap(tester, _photoAction);

        _expectSingleAvatarTarget(tester, photoPreview);
        expect(_draftEmojiText, findsNothing);
        expect(
          tester.getRect(photoPreview).right,
          lessThan(tester.getRect(_noteField('Name')).left),
        );

        await _tap(tester, photoPreview);
        await _tap(tester, _removeAvatarAction);
        final cleared = _singleAvatarTarget(tester);
        expect(_avatarFallback.hitTestable(), findsOneWidget);
        expect(
          cleared.right,
          lessThanOrEqualTo(tester.getRect(_noteField('Name')).left),
        );
        expect(photoPreview, findsNothing);
        expect(_draftEmojiText, findsNothing);

        await _tapAvatar(tester, cleared);
        expect(_emojiAction.hitTestable(), findsOneWidget);
        expect(_photoAction.hitTestable(), findsOneWidget);
        expect(_removeAvatarAction, findsNothing);
        // Select an action and dismiss its picker without making a selection.
        await _tap(tester, _emojiAction);
        await tester.binding.handlePopRoute();
        await _settle(tester);
        await tester.pump(kTenturaSheetCloseTapShield);
        await _enterName(tester);
        await _tap(tester, _save);

        expect(_added, findsOneWidget);
        server.expectCreatedOnceWithoutInviting();
        expect(server.creates.single.variables['emoji'], isNull);
        expect(server.wire.uploads, isEmpty);
      }, photos: [photo]);
    });

    testWidgets('tags stay visible while the note starts collapsed', (
      tester,
    ) async {
      final server = _SheetServer(tagNames: ['Семья', 'Работа']);
      await _withSheet(tester, server, (_) async {
        for (final tag in server.tagNames) {
          expect(find.widgetWithText(FilterChip, tag), findsOneWidget);
        }
        expect(
          _draftNote('Имя'),
          findsNothing,
          reason: 'The note starts collapsed',
        );
        for (final tag in server.tagNames) {
          expect(
            find.widgetWithText(FilterChip, tag).hitTestable(),
            findsOneWidget,
          );
        }
        await _tap(tester, _noteToggle);
        await tester.ensureVisible(_draftNote('Имя'));
        await tester.pumpAndSettle();
        expect(_draftNote('Имя').hitTestable(), findsOneWidget);
      }, locale: _ru);
    });

    testWidgets('a filled note stays open and is saved with the person', (
      tester,
    ) async {
      final server = _SheetServer();
      await _withSheet(tester, server, (_) async {
        await _enter(tester, _noteField('Имя'), 'Anna');
        await _tap(tester, _noteToggle);
        await _enter(tester, _expandedNote, _noteBody);
        await _tap(tester, _noteToggle);

        expect(_expandedNote, findsOneWidget);
        expect(find.text(_noteBody), findsOneWidget);
        await _tap(tester, addPersonAction('ru'));

        expect(personAddedHeading('ru', 'Anna'), findsOneWidget);
        server.expectCreatedOnceWithoutInviting();
        expect(server.noteWrites, hasLength(1));
        server.expectNoteWrite(server.noteWrites.single, _noteBody);
      }, locale: _ru);
    });

    testWidgets('an overlong note stays open with its validation error', (
      tester,
    ) async {
      final server = _SheetServer();
      await _withSheet(tester, server, (_) async {
        await _enter(tester, _noteField('Имя'), 'Anna');
        final save = addPersonAction('ru');
        expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
        await _tap(tester, _noteToggle);
        final body = 'а' * 4001;
        await _enter(tester, _expandedNote, body);
        if (tester.widget<FilledButton>(save).onPressed != null) {
          await _tap(tester, save);
        }
        await _tap(tester, _noteToggle);

        expect(_expandedNote, findsOneWidget);
        expect(find.text(body), findsOneWidget);
        final error = find.text('Введите не более 4 000 символов.');
        expect(error, findsOneWidget);
        await tester.ensureVisible(error);
        await _settle(tester);
        expect(error.hitTestable(), findsOneWidget);
        expect(server.creates, isEmpty);
        expect(server.noteWrites, isEmpty);
      }, locale: _ru);
    });

    for (final (language, locale, nameLabel, importLabel) in [
      (
        'English',
        const Locale('en'),
        'Name',
        RegExp('^Import (?:from )?contacts'),
      ),
      ('Russian', _ru, 'Имя', RegExp('^Импорт из контактов')),
    ]) {
      testWidgets('$language contact import is a text action below Save', (
        tester,
      ) async {
        var imports = 0;
        final server = _SheetServer();
        await _withSheet(
          tester,
          server,
          (_) async {
            final label = find.textContaining(importLabel);
            expect(label, findsOneWidget);
            final import = find.ancestor(
              of: label,
              matching: find.byType(TextButton),
            );
            expect(import, findsOneWidget);
            if (locale == _ru) {
              expect(
                find.widgetWithText(TextButton, 'Импорт из контактов…'),
                findsOneWidget,
              );
            }
            expect(
              tester.getTopLeft(import).dy,
              greaterThanOrEqualTo(
                tester.getBottomLeft(addPersonAction(locale.languageCode)).dy,
              ),
            );
            expect(
              tester.getTopLeft(import).dy,
              greaterThan(tester.getBottomLeft(_noteField(nameLabel)).dy),
            );
            expect(imports, 0);
            await _tap(tester, import);
            expect(imports, 1);
            expect(server.creates, isEmpty);
          },
          locale: locale,
          onImportContacts: (_) async => imports++,
        );
      });
    }

    testWidgets('English has a New person title and account-neutral subtitle', (
      tester,
    ) async {
      await _withSheet(tester, _SheetServer(), (_) async {
        _expectAccountNeutralCopy();
        final title = find.text('New person');
        expect(title, findsOneWidget);
        final titleBottom = tester.getBottomLeft(title).dy;
        final nameTop = tester.getTopLeft(_noteField('Name')).dy;
        final subtitle = find.byElementPredicate((element) {
          final widget = element.widget;
          if (widget is! RichText || widget.text.toPlainText().trim().isEmpty) {
            return false;
          }
          final box = element.renderObject! as RenderBox;
          final top = box.localToGlobal(Offset.zero).dy;
          return top >= titleBottom && top + box.size.height <= nameTop;
        }, description: 'non-empty subtitle between the title and Name');
        expect(subtitle.hitTestable(), findsWidgets);
      });
    });

    testWidgets('Russian title and subtitle explain what happens next', (
      tester,
    ) async {
      await _withSheet(tester, _SheetServer(), (_) async {
        expect(find.text('Новый человек'), findsOneWidget);
        expect(find.text(_ruSubtitle), findsOneWidget);
        _expectAccountNeutralCopy();
      }, locale: _ru);
    });

    testWidgets('Russian copy and controls fit a 360×640 phone at 130% text', (
      tester,
    ) async {
      const surface = Size(360, 640);
      final server = _SheetServer(tagNames: ['Семья', 'Работа']);
      await _withSheet(
        tester,
        server,
        (_) async {
          final name = _noteField('Имя');
          final context = tester.element(name);
          expect(MediaQuery.sizeOf(context), surface);
          expect(MediaQuery.textScalerOf(context).scale(10), 13);
          expect(tester.takeException(), isNull);
          _expectAccountNeutralCopy();
          for (final control in [
            find.text('Новый человек'),
            find.text(_ruSubtitle),
            name,
            for (final tag in server.tagNames)
              find.widgetWithText(FilterChip, tag),
            _noteToggle,
            addPersonAction('ru'),
            find.widgetWithText(TextButton, 'Импорт из контактов…'),
          ]) {
            expect(control.hitTestable(), findsOneWidget);
            final rect = tester.getRect(control);
            expect(rect.left, greaterThanOrEqualTo(0));
            expect(rect.top, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(surface.width));
            expect(rect.bottom, lessThanOrEqualTo(surface.height));
          }
        },
        locale: _ru,
        surface: surface,
        textScaler: const TextScaler.linear(1.3),
      );
    });
    testWidgets(
      'Russian note and actions fit above the keyboard at 130% text',
      (
        tester,
      ) async {
        const surface = Size(360, 640);
        const keyboard = 230.0;
        final server = _SheetServer(tagNames: ['Семья', 'Работа']);
        await _withSheet(
          tester,
          server,
          (_) async {
            await _enter(tester, _noteField('Имя'), 'Anna');
            final note = await _openNote(tester, 'ru');
            await _enter(tester, note, _noteBody);
            tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
            addTearDown(tester.view.resetViewInsets);
            await _settle(tester);

            final edit = find.descendant(
              of: note,
              matching: find.byType(EditableText),
            );
            expect(
              tester.widget<EditableText>(edit).focusNode.hasFocus,
              isTrue,
            );
            expect(tester.testTextInput.hasAnyClients, isTrue);
            expect(
              MediaQuery.viewInsetsOf(tester.element(note)).bottom,
              keyboard,
            );

            for (final control in [
              note,
              addPersonAction('ru'),
              find.widgetWithText(TextButton, 'Импорт из контактов…'),
            ]) {
              expect(control, findsOneWidget);
              await tester.ensureVisible(control);
              await _settle(tester);
              expect(control.hitTestable(), findsOneWidget);
              final rect = tester.getRect(control);
              expect(rect.left, greaterThanOrEqualTo(0));
              expect(rect.top, greaterThanOrEqualTo(0));
              expect(rect.right, lessThanOrEqualTo(surface.width));
              expect(rect.bottom, lessThanOrEqualTo(surface.height - keyboard));
            }
            expect(find.text(_noteBody), findsOneWidget);
            expect(tester.takeException(), isNull);
          },
          locale: _ru,
          surface: surface,
          textScaler: const TextScaler.linear(1.3),
        );
      },
    );
  });

  group('Saving a private note when adding a person', () {
    testWidgets('a multiline note is saved and can be read on the new person', (
      tester,
    ) async {
      final server = _SheetServer();
      await _withSheet(tester, server, (notes) async {
        await _enterName(tester);
        final field = await _openNote(tester, 'en');
        expect(field, findsOneWidget);
        expect(tester.widget<TextField>(field).maxLines, isNot(1));
        await _enter(tester, field, _noteBody);
        await _tap(tester, _save);

        expect(_title, findsNothing);
        expect(_added, findsOneWidget);
        await _tap(tester, skipPersonInvite('en'));
        expect(_added, findsNothing);
        server.expectCreatedOnceWithoutInviting();
        expect(server.noteWrites, hasLength(1));
        server.expectNoteWrite(server.noteWrites.single, _noteBody);
        expect(
          await notes.read(PhantomNoteSubject(server.wire.createdIds.single)),
          [(body: _noteBody, mergedFrom: null)],
        );
      });
    });

    for (final (description, body) in [('empty', ''), ('whitespace', ' \n ')]) {
      testWidgets('a note containing $description sends no note write', (
        tester,
      ) async {
        final server = _SheetServer();
        await _withSheet(tester, server, (_) async {
          await _enterName(tester);
          await _enter(tester, await _openNote(tester, 'en'), body);
          await _tap(tester, _save);

          expect(_title, findsNothing);
          expect(_added, findsOneWidget);
          await _tap(tester, skipPersonInvite('en'));
          expect(_added, findsNothing);
          server.expectCreatedOnceWithoutInviting();
          expect(server.noteWrites, isEmpty);
        });
      });
    }

    testWidgets('a note over 4,000 characters prevents creating the person', (
      tester,
    ) async {
      final server = _SheetServer();
      await _withSheet(tester, server, (_) async {
        await _enterName(tester);
        await _enter(tester, await _openNote(tester, 'en'), 'a' * 4001);
        expect(_save, findsOneWidget);
        // Validation can run on edit or on submit.
        if (tester.widget<FilledButton>(_save).onPressed != null) {
          await _tap(tester, _save);
        }

        expect(find.text('Use 4,000 characters or fewer.'), findsOneWidget);
        expect(_title, findsOneWidget);
        expect(server.creates, isEmpty);
        expect(server.noteWrites, isEmpty);
      });
    });

    testWidgets('retrying a rejected note uses the person already created', (
      tester,
    ) async {
      final server = _SheetServer(rejectFirstNote: true);
      await _withSheet(tester, server, (notes) async {
        await _enterName(tester);
        await _enter(tester, await _openNote(tester, 'en'), _noteBody);
        await _tap(tester, _save);

        expect(_title, findsNothing);
        expect(_added, findsOneWidget);
        expect(_warning('note'), findsOneWidget);
        server.expectCreatedOnceWithoutInviting();
        server.expectNoteWrite(server.noteWrites.single, _noteBody);

        await _tap(tester, _retry);

        expect(_added, findsOneWidget);
        expect(_warning('note'), findsNothing);
        await _tap(tester, skipPersonInvite('en'));
        server.expectCreatedOnceWithoutInviting();
        expect(server.noteWrites, hasLength(2));
        server.expectNoteWrite(server.noteWrites.last, _noteBody);
        expect(
          await notes.read(PhantomNoteSubject(server.wire.createdIds.single)),
          [(body: _noteBody, mergedFrom: null)],
        );
      });
    });

    testWidgets(
      'the private-note label is Russian on a compact Russian sheet',
      (
        tester,
      ) async {
        final english = _arb('en');
        final russian = _arb('ru');
        expect(english['personNoteLabel'], 'Private note');
        for (final key in [
          'personNoteLabel',
          'personNoteAddHint',
          'personNoteTooLong',
        ]) {
          expect(
            english[key],
            isA<String>().having((s) => s.isNotEmpty, 'has text', isTrue),
          );
          expect(
            russian[key],
            isA<String>().having((s) => s.isNotEmpty, 'has text', isTrue),
          );
          expect(russian[key], isNot(english[key]));
        }
        await _withSheet(tester, _SheetServer(), (_) async {
          expect(addPersonAction('ru'), findsOneWidget);
          expect(_noteToggle, findsOneWidget);
          final field = await _openNote(tester, 'ru');
          final label =
              tester.widget<TextField>(field).decoration?.labelText ??
              tester.widget<Text>(_noteToggle).data;
          expect(label, anyOf('Заметка', russian['personNoteLabel']));
          expect(
            _noteField(english['personNoteLabel']! as String),
            findsNothing,
          );
          await tester.ensureVisible(field);
          await _settle(tester);
          expect(field.hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
        }, locale: const Locale('ru'));
      },
    );
  });

  group('Editing a draft photo before adding a person', () {
    for (final replace in [false, true]) {
      testWidgets(
        replace
            ? 'a replacement photo is the only one uploaded and retried'
            : 'removing the draft photo creates the person without uploading',
        (tester) async {
          final server = _SheetServer(rejectFirstPhoto: replace);
          final original = Uint8List.fromList(server.wire.pickedBytes);
          final replacement = img.encodeJpg(img.Image(width: 5, height: 7));
          await _withSheet(
            tester,
            server,
            (_) async {
              await _enterName(tester);
              await _tapAvatar(tester, _singleAvatarTarget(tester));
              await _tap(tester, _photoAction);
              final first = _draftPhoto(original);
              final second = _draftPhoto(replacement);
              expect(first, findsOneWidget);
              await _tap(tester, first);
              expect(_photoAction.hitTestable(), findsOneWidget);
              expect(_removeAvatarAction.hitTestable(), findsOneWidget);
              await _tap(tester, replace ? _photoAction : _removeAvatarAction);
              expect(first, findsNothing);
              expect(second, replace ? findsOneWidget : findsNothing);
              expect(server.wire.uploads, isEmpty);
              await _tap(tester, _save);

              expect(_added, findsOneWidget);
              expect(_photoAction, findsNothing);
              expect(_removeAvatarAction, findsNothing);
              server.expectCreatedOnceWithoutInviting();
              if (replace) {
                final rejected = server.wire.uploads.single;
                expect(rejected.file, orderedEquals(replacement));
                expect(_warning('photo'), findsOneWidget);
                await _tap(tester, _retry);
                expect(_warning('photo'), findsNothing);
                expect(_added, findsOneWidget);
                expect(server.wire.uploads, hasLength(2));
                for (final upload in server.wire.uploads) {
                  expect(upload.file, orderedEquals(replacement));
                  expect(
                    upload.variables['subjectPhantomId'],
                    server.wire.createdIds.single,
                  );
                }
              } else {
                expect(server.wire.uploads, isEmpty);
              }
              await _tap(tester, skipPersonInvite('en'));
              server.expectCreatedOnceWithoutInviting();
            },
            photos: [original, replacement],
          );
        },
      );
    }
  });
}

/// Layout identifies the available buttons even when their icons or labels
/// differ. The unique target must also contain the preview we will tap.
Rect _singleAvatarTarget(WidgetTester tester) {
  final view = tester.binding.renderViews.single;
  final root = view.owner!.semanticsOwner!.rootSemanticsNode!;
  final sheet = tester.getRect(find.byType(TenturaSheetDismissGuard));
  // These scenarios supply no tags. All other tap targets on the draft
  // are the fixed form actions or the text fields.
  final formAction = RegExp(
    r'^(?:Close|(?:Private )?Note|Add to (?:the )?map|Import (?:from )?contacts(?:…|\.\.\.)?)$',
    caseSensitive: false,
  );
  final targets = <(String, Rect)>[];
  void visit(SemanticsNode node, Matrix4 parentTransform) {
    final transform = parentTransform.clone();
    if (node.transform case final local?) transform.multiply(local);
    final rect = MatrixUtils.transformRect(transform, node.rect);
    final data = node.getSemanticsData();
    if (!node.isMergedIntoParent &&
        data.hasAction(SemanticsAction.tap) &&
        !data.flagsCollection.isHidden &&
        !data.flagsCollection.isTextField &&
        sheet.inflate(0.5).intersect(rect) == rect &&
        !formAction.hasMatch(data.label.trim()) &&
        !formAction.hasMatch(data.tooltip.trim())) {
      targets.add((data.label, rect));
    }
    node.visitChildren((child) {
      visit(child, transform);
      return true;
    });
  }

  final scale = 1 / tester.view.devicePixelRatio;
  visit(root, Matrix4.diagonal3Values(scale, scale, 1));
  expect(
    targets,
    hasLength(1),
    reason: 'The draft exposes exactly one avatar tap target',
  );
  return targets.single.$2;
}

void _expectSingleAvatarTarget(WidgetTester tester, Finder preview) {
  final target = _singleAvatarTarget(tester);
  expect(preview.hitTestable(), findsOneWidget);
  expect(target.contains(tester.getCenter(preview)), isTrue);
}

Future<void> _tapAvatar(WidgetTester tester, Rect target) async {
  await tester.tapAt(target.center);
  await _settle(tester);
}

Finder get _avatarFallback => find.descendant(
  of: find.byWidgetPredicate(
    (widget) =>
        widget is PopupMenuButton<dynamic> && widget.tooltip == 'Edit avatar',
  ),
  matching: find.descendant(
    of: find.byType(CircleAvatar),
    matching: find.byIcon(Icons.person_outline),
  ),
);

Finder _draftPhoto(List<int> photo) => find.byWidgetPredicate(
  (widget) {
    if (widget is! Image) return false;
    final provider = switch (widget.image) {
      ResizeImage(:final imageProvider) => imageProvider,
      final image => image,
    };
    return provider is MemoryImage && listEquals(provider.bytes, photo);
  },
  description: 'image displaying the picked photo',
);

Finder get _draftEmojiText => find.text(_draftEmoji);

Finder get _emojiAction => _avatarAction('emoji');
Finder get _photoAction => _avatarAction('photo');
Finder _avatarAction(String subject) => find.textContaining(
  RegExp(
    '^(?:(?:choose|pick|select|add|change|replace) (?:an? )?)?$subject[…]*\$',
    caseSensitive: false,
  ),
  findRichText: true,
);

Finder get _removeAvatarAction => find.textContaining(
  RegExp(
    r'^(?:remove|clear)(?: (?:avatar|photo|emoji))?$',
    caseSensitive: false,
  ),
  findRichText: true,
);

Future<void> _chooseDraftEmoji(WidgetTester tester) async {
  await _tap(tester, _emojiAction);
  await _tap(tester, _draftEmojiText);
  await tester.pump(kTenturaSheetCloseTapShield);
}

Finder get _noteToggle {
  final labels = find.text('Заметка');
  expect(labels, findsWidgets, reason: 'The sheet has a note expansion row');
  return labels.first;
}

Future<Finder> _openNote(WidgetTester tester, String locale) async {
  expect(find.byType(TextField), findsOneWidget);
  expect(find.byType(TextField).hitTestable(), findsOneWidget);
  final toggle = find.textContaining(
    locale == 'ru'
        ? RegExp(r'^Заметка$')
        : RegExp(r'^(?:Private )?Note$', caseSensitive: false),
  );
  await _tap(tester, toggle);
  return _expandedNote;
}

Finder _draftNote(String nameLabel) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText != nameLabel,
  description: 'draft note input distinct from the Name field',
);

Finder get _expandedNote {
  final fields = find.byType(TextField);
  expect(fields, findsNWidgets(2));
  return fields.last;
}

void _expectAccountNeutralCopy() {
  expect(
    find.textContaining(
      RegExp(
        'нет в Тентуре|not on Tentura|нет аккаунта|no account',
        caseSensitive: false,
      ),
      findRichText: true,
    ),
    findsNothing,
  );
}

Map<String, Object?> _arb(String language) =>
    jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
        as Map<String, Object?>;

Finder _noteField(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
  description: 'text field labelled "$label"',
);

Future<void> _enterName(WidgetTester tester) =>
    _enter(tester, _noteField('Name'), 'Anna');

Future<void> _enter(WidgetTester tester, Finder field, String text) async {
  expect(field, findsOneWidget);
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  await _settle(tester);
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 40),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 3),
  );
}

Future<void> _withSheet(
  WidgetTester tester,
  _SheetServer server,
  Future<void> Function(PersonNoteRepositoryPort) scenario, {
  Locale locale = const Locale('en'),
  List<Uint8List> photos = const [],
  Future<void> Function(BuildContext)? onImportContacts,
  Size? surface,
  TextScaler? textScaler,
}) async {
  if (surface == null) {
    await usePhoneSurface(tester);
  } else {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = surface;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
  }
  await server.wire.run((remote) async {
    final realtime = buildTestRealtimeSync();
    final tags = PeopleTagsCase(
      PeopleTagsRepository(remote),
      realtime.case_,
      env: const Env(),
      logger: Logger.detached('AddPersonSheetTest'),
    );
    final notes = PersonNoteRepository(remote);
    final services = GetIt.I
      ..pushNewScope(
        init: (scope) {
          scope
            ..registerSingleton<Logger>(Logger.detached('AddPersonFeedback'))
            ..registerSingleton<RemoteApiService>(remote)
            ..registerSingleton<ImageRepository>(_Gallery(photos))
            ..registerSingleton<PeopleTagsCase>(tags)
            ..registerSingleton<PhantomRepositoryPort>(
              PhantomRepository(remote),
            )
            ..registerSingleton<PersonNoteRepositoryPort>(notes);
        },
      );
    addTearDown(() async {
      await services.popScope();
      await tags.dispose();
      await realtime.port.dispose();
    });
    await tags.load();
    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: locale,
          builder: textScaler == null
              ? null
              : (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(textScaler: textScaler),
                  child: child!,
                ),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => unawaited(
                  showAddPerson(
                    context,
                    position: const ConstellationAnchorPosition(
                      xUnits: 1.5,
                      yUnits: -2.25,
                      coordinateSpaceVersion: 1,
                    ),
                    onImportContacts: onImportContacts ?? (_) async {},
                  ),
                ),
                child: const Text(_openLabel),
              ),
            ),
          ),
        ),
      );
      await _tap(tester, find.text(_openLabel));
      expect(tester.takeException(), isNull);
      await scenario(notes);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
  // Complete Ferry's deferred request bookkeeping after the readback.
  await tester.pump(Duration.zero);
}

final class _Gallery extends ImageRepository {
  _Gallery(this.photos);

  final List<Uint8List> photos;
  int _next = 0;

  @override
  Future<ImagePicked?> pickImage() async {
    expect(_next, lessThan(photos.length));
    final index = _next++;
    return ImagePicked(bytes: photos[index], fileName: 'portrait-$index.jpg');
  }
}

final class _SheetServer {
  _SheetServer({
    this.rejectFirstNote = false,
    this.rejectFirstPhoto = false,
    this.tagNames = const [],
  }) {
    wire = PrivateAvatarWire(responseFor: _respond);
  }

  final bool rejectFirstNote;
  final bool rejectFirstPhoto;
  final List<String> tagNames;
  late final PrivateAvatarWire wire;
  final _notes = <String, String>{};

  Iterable<AvatarWireCall> _calls(String field) =>
      wire.calls.where((call) => call.field == field);

  Iterable<AvatarWireCall> get creates => _calls('phantomCreate');
  Iterable<AvatarWireCall> get noteWrites => _calls('personNoteUpsert');

  void expectCreatedOnceWithoutInviting() {
    expect(creates, hasLength(1));
    expect(creates.single.variables['name'], 'Anna');
    expect(wire.createdIds, hasLength(1));
    expect(_calls('phantomInviteEnsure'), isEmpty);
  }

  void expectNoteWrite(AvatarWireCall call, String body) {
    expect(call.variables['subjectPhantomId'], wire.createdIds.single);
    expect(call.variables['subjectUserId'], isNull);
    expect(call.variables['body'], body);
  }

  Object? _respond(AvatarWireCall call) {
    switch (call.field) {
      case 'personTags':
        return [
          for (final (index, tag) in tagNames.indexed)
            {
              '__typename': 'v2_PersonTag',
              'id': 'tag-$index',
              'name': tag,
              'glyph': 'Д',
              'color': 2,
              'ord': index,
              'count': 0,
              'countOffField': 0,
            },
        ];
      case 'personTagMemberships':
      case 'personAutoTags':
        return <Object>[];
      case 'personNoteUpsert':
        final id = call.variables['subjectPhantomId']! as String;
        expect(wire.createdIds, contains(id));
        if (rejectFirstNote && noteWrites.length == 1) return false;
        _notes[id] = call.variables['body']! as String;
        return true;
      case 'personNote':
        final id = call.variables['subjectPhantomId'];
        return [
          if (_notes[id] case final body?)
            {
              '__typename': 'PersonNoteSection',
              'body': body,
              'subjectPhantomId': id,
              'phantomName': null,
            },
        ];
      case 'personPrivateAvatarUpload':
        if (rejectFirstPhoto && wire.uploads.length == 1) return false;
        return null;
      default:
        return null;
    }
  }
}
