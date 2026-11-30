@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:image/image.dart' as img;
import 'package:logging/logging.dart';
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

import '../../support/phone_surface.dart';
import '../../support/test_realtime_sync.dart';
import 'fixtures/private_avatar_wire.dart';

const _noteBody = 'met at climbing';
const _openLabel = 'Open Add person';
final _save = find.widgetWithText(FilledButton, 'Save without inviting');
final _title = find.text('Add someone not on Tentura yet');
final _saveError = find.text('Something went wrong. Please try again.');

void main() {
  group('Saving a private note when adding a person', () {
    testWidgets('a multiline note is saved and can be read on the new person', (
      tester,
    ) async {
      final server = _SheetServer();
      await _withSheet(tester, server, (notes) async {
        await _enterName(tester);
        final field = _noteField('Private note');
        expect(field, findsOneWidget);
        expect(tester.widget<TextField>(field).maxLines, isNot(1));
        await _enter(tester, field, _noteBody);
        await _tap(tester, _save);

        expect(_title, findsNothing);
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
          await _enter(tester, _noteField('Private note'), body);
          await _tap(tester, _save);

          expect(_title, findsNothing);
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
        await _enter(tester, _noteField('Private note'), 'a' * 4001);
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
        await _enter(tester, _noteField('Private note'), _noteBody);
        await _tap(tester, _save);

        expect(_title, findsOneWidget);
        expect(_saveError.hitTestable(), findsOneWidget);
        expect(tester.widget<FilledButton>(_save).onPressed, isNotNull);
        server.expectCreatedOnceWithoutInviting();
        server.expectNoteWrite(server.noteWrites.single, _noteBody);

        await _tap(tester, _save);

        expect(_title, findsNothing);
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
          final field = _noteField(russian['personNoteLabel']! as String);
          expect(field, findsOneWidget);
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

  group('Recovering from a rejected photo when adding a person', () {
    for (final replace in [false, true]) {
      testWidgets(
        replace
            ? 'changing the rejected photo uploads only the replacement on retry'
            : 'removing the rejected photo saves the same person without uploading again',
        (tester) async {
          final server = _SheetServer(rejectFirstPhoto: true);
          final original = Uint8List.fromList(server.wire.pickedBytes);
          final replacement = img.encodeJpg(img.Image(width: 5, height: 7));
          await _withSheet(
            tester,
            server,
            (_) async {
              await _enterName(tester);
              await _tap(tester, find.text('Add photo'));
              await _tap(tester, _save);

              expect(_title, findsOneWidget);
              expect(_saveError.hitTestable(), findsOneWidget);
              server.expectCreatedOnceWithoutInviting();
              final rejected = server.wire.uploads.single;
              expect(rejected.file, orderedEquals(original));
              expect(
                rejected.variables['subjectPhantomId'],
                server.wire.createdIds.single,
              );
              final change = find.widgetWithText(
                OutlinedButton,
                'Change photo',
              );
              final remove = find.byWidgetPredicate(
                (widget) =>
                    widget is IconButton && widget.tooltip == 'Remove photo',
                description: 'Remove photo button',
              );
              expect(
                [
                  tester.widget<OutlinedButton>(change).onPressed != null,
                  tester.widget<IconButton>(remove).onPressed != null,
                ],
                [true, true],
                reason: 'Both recovery actions are enabled after the rejection',
              );
              await _tap(tester, replace ? change : remove);
              await _tap(tester, _save);

              expect(_title, findsNothing);
              server.expectCreatedOnceWithoutInviting();
              expect(server.wire.uploads, hasLength(replace ? 2 : 1));
              if (replace) {
                final retried = server.wire.uploads.last;
                expect(retried.file, orderedEquals(replacement));
                expect(
                  retried.variables['subjectPhantomId'],
                  server.wire.createdIds.single,
                );
              }
            },
            photos: [original, replacement],
          );
        },
      );
    }
  });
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
}) async {
  await usePhoneSurface(tester);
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
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => unawaited(
                  showPhantomCreateSheet(
                    context,
                    position: const ConstellationAnchorPosition(
                      xUnits: 1.5,
                      yUnits: -2.25,
                      coordinateSpaceVersion: 1,
                    ),
                    onPhotoSaved: () async {},
                    onImportContacts: (_) async {},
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
  }) {
    wire = PrivateAvatarWire(responseFor: _respond);
  }

  final bool rejectFirstNote;
  final bool rejectFirstPhoto;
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
