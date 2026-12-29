@Tags(['add-person-lifecycle'])
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/data/service/network_reachability.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/domain/port/network_reachability_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/phantoms/data/repository/person_note_repository.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/person_note_repository_port.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/share_link.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../support/phantom_capacity_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import 'fixtures/open_add_person.dart';
import 'fixtures/private_avatar_wire.dart';

const _name = 'Аня';
const _note = 'Вместе ходим в походы';
const _tagId = 'PT0123456789ab';
const _tagName = 'Друзья';
const _open = 'Open add-person sheet';
const _heading = 'Аня теперь на вашей карте';
const _share = 'Отправить приглашение…';
const _copy = 'Скопировать ссылку';
const _notNow = 'Не сейчас';
const _retry = 'Повторить';
const _done = 'Готово';
const _shareAgain = 'Отправить ещё раз…';
const _inviteError = 'Аня уже на карте. Пригласить можно позже из её карточки.';

final _tagWord = RegExp('метк', caseSensitive: false);
final _noteWord = RegExp('заметк', caseSensitive: false);
final _sheet = find.byType(BottomSheet);
final _discard = find.byType(TenturaConfirmDialog);

void main() {
  group('Prefilled draft lifecycle', () {
    for (final exit in [_Exit.close, _Exit.scrim, _Exit.back, _Exit.escape]) {
      testWidgets('untouched name asks before discarding via ${exit.label}', (
        tester,
      ) async {
        final server = _Server();
        final ids = <String>[];
        var saves = 0;
        await _withSheet(
          tester,
          server,
          (l10n) async {
            final name = _field(l10n.personCreateName);
            await _dismiss(tester, exit);
            expect(_discard, findsOneWidget);
            await _tap(tester, find.text(l10n.composerDiscardKeepEditing));
            expect(_discard, findsNothing);
            expect(_editable(tester, name).controller.text, _name);
            await _dismiss(tester, exit);
            expect(_discard, findsOneWidget);
            await _tap(tester, find.text(l10n.composerDiscardConfirm));
            expect(_sheet, findsNothing);
            expect(server.names, isEmpty);
            expect(ids, isEmpty);
            expect(saves, 0);
          },
          initialName: _name,
          onPersonCreated: (id) async => ids.add(id),
          onSaved: () async {
            saves++;
          },
        );
      });
    }

    for (final detail in ['tag', 'note', 'photo']) {
      testWidgets(
        'retrying a failed $detail keeps the acknowledged ID and repeats only that write',
        (tester) async {
          final server = _Server()
            ..rejectTags = detail == 'tag'
            ..rejectNote = detail == 'note'
            ..rejectPhoto = detail == 'photo';
          final ids = <String>[];
          var saves = 0;
          await _withSheet(
            tester,
            server,
            (l10n) async {
              expect(
                _editable(
                  tester,
                  _field(l10n.personCreateName),
                ).controller.text,
                _name,
              );
              await _tap(tester, find.widgetWithText(FilterChip, _tagName));
              await _enter(tester, await _openNote(tester, l10n), _note);
              await _chooseAvatarAction(tester, l10n, l10n.personPhotoAdd);
              await _tap(tester, _primary);

              expect(server.names, [_name]);
              final id = server.wire.createdIds.single;
              expect(ids, [id]);
              expect(saves, 1);
              expect(find.text(_heading), findsOneWidget);
              final initialTags = server.calls('personTagMembersApply');
              expect(initialTags, isNotEmpty);
              for (final tag in initialTags) {
                _expectTagWrite(tag, id);
              }
              _expectNoteWrite(server.calls('personNoteUpsert').single, id);
              final photo = server.wire.uploads.single;
              expect(photo.variables['subjectPhantomId'], id);
              expect(photo.file, orderedEquals(server.wire.pickedBytes));

              server
                ..rejectTags = false
                ..rejectNote = false
                ..rejectPhoto = false;
              final before = server.wire.calls.length;
              await _tap(tester, find.text(_retry));

              expect(server.names, [_name]);
              expect(ids, [id]);
              expect(saves, 2);
              expect(find.text(_heading), findsOneWidget);
              expect(find.text(_retry), findsNothing);
              final retried = server.wire.calls
                  .skip(before)
                  .where((call) => call.isMutation)
                  .single;
              switch (detail) {
                case 'tag':
                  expect(retried.field, 'personTagMembersApply');
                  _expectTagWrite(retried, id);
                case 'note':
                  expect(retried.field, 'personNoteUpsert');
                  _expectNoteWrite(retried, id);
                case 'photo':
                  expect(retried.field, 'personPrivateAvatarUpload');
                  expect(retried.variables['subjectPhantomId'], id);
                  expect(retried.file, orderedEquals(photo.file!));
              }
            },
            initialName: _name,
            onPersonCreated: (id) async => ids.add(id),
            onSaved: () async {
              saves++;
            },
          );
        },
      );
    }

    testWidgets(
      'a lost create acknowledgement locks the name without reporting an ID or creating twice',
      (tester) async {
        final server = _Server()..loseCreateResponse = true;
        final ids = <String>[];
        var saves = 0;
        await _withSheet(
          tester,
          server,
          (l10n) async {
            final name = _field(l10n.personCreateName);
            expect(_editable(tester, name).controller.text, _name);
            for (var attempt = 0; attempt < 2; attempt++) {
              await _tap(tester, _primary);
              expect(server.names, [_name]);
              expect(_editable(tester, name).controller.text, _name);
              expect(_editable(tester, name).readOnly, isTrue);
              expect(
                find.text(l10n.personCreateCheckField, findRichText: true),
                findsOneWidget,
              );
              expect(find.text(_heading), findsNothing);
              expect(ids, isEmpty);
              expect(saves, 0);
            }
          },
          initialName: _name,
          onPersonCreated: (id) async => ids.add(id),
          onSaved: () async {
            saves++;
          },
        );
      },
    );

    for (final exit in _Exit.values) {
      testWidgets(
        'saving then leaving via ${exit.label} does not deliver or publish anything',
        (tester) async {
          final server = _Server();
          final delivery = _Delivery(tester);
          await _withSheet(tester, server, (_) async {
            await _tap(tester, _primary);
            expect(find.text(_heading), findsOneWidget);
            for (final leave in [false, true]) {
              if (leave) {
                await _dismiss(tester, exit);
                expect(_sheet, findsNothing);
                expect(_discard, findsNothing);
              }
              expect(server.names, [_name]);
              // A plain draft has no detail writes, so creation is the only
              // mutation allowed, including on the way out of the invite step.
              expect(
                server.wire.calls
                    .where((call) => call.isMutation)
                    .map((call) => call.field),
                ['phantomCreate'],
              );
              expect(delivery.copied, isEmpty);
              expect(delivery.shared, isEmpty);
            }
          }, initialName: _name);
        },
      );
    }

    for (final copyFirst in [true, false]) {
      testWidgets(
        copyFirst
            ? 'copy then share explicitly delivers one link and reports the person once'
            : 'opening share then copying explicitly reuses one link and reports the person once',
        (tester) async {
          final server = _Server();
          // If the user closes system sharing without sending, the same saved
          // step still offers Copy link. Keep that existing delivery behavior.
          final delivery = copyFirst
              ? _Delivery(tester)
              : _Delivery(tester, shareResponse: '');
          final ids = <String>[];
          await _withSheet(
            tester,
            server,
            (l10n) async {
              await _tap(tester, _primary);
              expect(find.text(_heading), findsOneWidget);
              expect(server.calls('phantomInviteEnsure'), isEmpty);
              expect(delivery.shared, isEmpty);
              expect(delivery.copied, isEmpty);
              await _tap(tester, find.text(copyFirst ? _copy : _share));
              final payload = _invitePayload(l10n);
              expect(delivery.copied, copyFirst ? [payload] : isEmpty);
              expect(delivery.shared, copyFirst ? isEmpty : [payload]);
              _expectOneInvite(server);
              expect(ids, [server.wire.createdIds.single]);

              await _tap(tester, find.text(copyFirst ? _shareAgain : _copy));
              expect(delivery.shared, [payload]);
              expect(delivery.copied, [payload]);
              _expectOneInvite(server);
              expect(server.names, [_name]);
              expect(ids, [server.wire.createdIds.single]);
            },
            initialName: _name,
            onPersonCreated: (id) async => ids.add(id),
          );
        },
      );
    }
  });

  group('Add-person form on a compact phone', () {
    for (final language in ['en', 'ru']) {
      testWidgets(
        'keeps an offline draft editable and saves it after reconnecting ($language)',
        (
          tester,
        ) async {
          final server = _Server();
          final reachability = NetworkReachability.forTesting();
          addTearDown(reachability.dispose);
          var offline = false;
          await _withSheet(
            tester,
            server,
            (l10n) async {
              final name = _field(l10n.personCreateName);
              final note = await _openNote(tester, l10n);
              final tag = find.widgetWithText(FilterChip, _tagName);
              await _enter(tester, name, _name);
              await _enter(tester, note, _note);
              await _tap(tester, tag);

              // Known offline before Save, unlike a lost response after dispatch.
              offline = true;
              reachability.reportTransportFailure();
              await _tap(tester, _primary);
              expect(
                server.calls('phantomCreate'),
                isEmpty,
                reason:
                    'Known offline: the save failed before reaching the server',
              );
              expect(find.text(l10n.personCreateTitle), findsOneWidget);
              expect(_editable(tester, name).controller.text, _name);
              expect(_editable(tester, note).controller.text, _note);
              expect(tester.widget<FilterChip>(tag).selected, isTrue);
              expect(
                _editable(tester, name).readOnly,
                isFalse,
                reason: 'A save rejected before dispatch must unlock the name',
              );
              expect(
                _editable(tester, note).readOnly,
                isFalse,
                reason: 'A save rejected before dispatch must unlock the note',
              );
              _expectPersonActions(tester, l10n, enabled: true);
              expect(tester.widget<FilterChip>(tag).onSelected, isNotNull);

              offline = false;
              reachability.reportSuccess();
              await _settle(tester);
              await _tap(tester, _primary);
              expect(
                server.names,
                [_name],
                reason:
                    'The retry sends exactly one create with the original name',
              );
              final id = server.wire.createdIds.single;
              _expectTagWrite(server.calls('personTagMembersApply').single, id);
              _expectNoteWrite(server.calls('personNoteUpsert').single, id);
              expect(
                find.text(l10n.personAddedToMapHeading(_name)),
                findsOneWidget,
              );
            },
            language: language,
            reachability: reachability,
            beforeRequest: (_) {
              if (offline) {
                throw const SocketException('Network is unreachable');
              }
            },
          );
        },
      );
    }
  });

  group('Invite delivery', () {
    testWidgets('keeps the send and copy actions after sharing is cancelled', (
      tester,
    ) async {
      final server = _Server();
      final delivery = _Delivery(tester, shareResponse: '');
      await _withSheet(tester, server, (l10n) async {
        await _createPerson(tester, l10n, server);
        final primary = find.widgetWithText(FilledButton, _share);

        await shareLink(
          tester.element(primary),
          link: _inviteLink,
          text: _inviteLink,
        );
        await _settle(tester);
        expect(delivery.shared, [_inviteLink]);
        expect(find.byType(SnackBar), findsNothing);

        await _tap(tester, primary);
        expect(delivery.shared.last, _invitePayload(l10n));
        expect(delivery.copied, isEmpty);
        _expectOneInvite(server);
        expect(primary, findsOneWidget);
        expect(tester.widget<FilledButton>(primary).onPressed, isNotNull);
        expect(
          tester
              .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, _copy),
              )
              .onPressed,
          isNotNull,
        );
        expect(
          tester
              .widget<TextButton>(find.widgetWithText(TextButton, _notNow))
              .onPressed,
          isNotNull,
        );
        expect(_inviteStatus(TenturaTone.good), findsNothing);
        expect(_inviteStatus(TenturaTone.danger), findsNothing);
      });
    });

    for (final (language, sent) in [
      ('ru', 'Ссылка отправлена'),
      ('en', 'Link sent'),
    ]) {
      testWidgets('confirms a completed share as sent ($language)', (
        tester,
      ) async {
        final server = _Server();
        final delivery = _Delivery(tester);
        await _withSheet(tester, server, (l10n) async {
          await _createPerson(tester, l10n, server);
          await _tap(tester, _primary);
          expect(delivery.shared, [_invitePayload(l10n)]);
          expect(delivery.copied, isEmpty);
          _expectOneInvite(server);
          await _expectDelivered(tester, l10n, sent);
        }, language: language);
      });
    }

    for (final (language, copied, sharingThrows, clipboardThrows, description)
        in [
          (
            'ru',
            'Ссылка скопирована',
            false,
            false,
            'confirms an unavailable share as copied',
          ),
          (
            'en',
            'Link copied',
            false,
            false,
            'confirms an unavailable share as copied',
          ),
          (
            'ru',
            'Ссылка скопирована',
            true,
            false,
            'confirms a share that cannot open as copied',
          ),
          (
            'ru',
            'Ссылка скопирована',
            false,
            true,
            'offers the invite link when sharing and copying are unavailable',
          ),
        ]) {
      testWidgets('$description ($language)', (tester) async {
        final server = _Server();
        final delivery = _Delivery(
          tester,
          shareResponse: 'dev.fluttercommunity.plus/share/unavailable',
          shareDenied: sharingThrows,
        )..clipboardDenied = clipboardThrows;
        await _withSheet(tester, server, (l10n) async {
          await _createPerson(tester, l10n, server);
          await _tap(tester, _primary);
          final payload = _invitePayload(l10n);
          expect(delivery.shared, [payload]);
          expect(delivery.copied, [payload]);
          _expectOneInvite(server);
          if (clipboardThrows) {
            await _expectClipboardDenied(tester, l10n);
          } else {
            await _expectDelivered(tester, l10n, copied);
          }
        }, language: language);
      });
    }

    for (final (language, copied) in [
      ('ru', 'Ссылка скопирована'),
      ('en', 'Link copied'),
    ]) {
      testWidgets('confirms a successful copy ($language)', (tester) async {
        final server = _Server();
        final delivery = _Delivery(tester);
        await _withSheet(tester, server, (l10n) async {
          await _createPerson(tester, l10n, server);
          final copy = find.widgetWithText(OutlinedButton, l10n.personCopyLink);
          await _expectLegacyCopyFeedback(
            tester,
            copy,
            language == 'ru'
                ? 'Ссылка скопирована в буфер обмена'
                : 'The link has been copied to the clipboard',
          );
          expect(delivery.copied, [_inviteLink]);
          delivery.copied.clear();
          await _tap(tester, copy);
          expect(delivery.copied, [_invitePayload(l10n)]);
          expect(delivery.shared, isEmpty);
          _expectOneInvite(server);
          await _expectDelivered(tester, l10n, copied);
        }, language: language);
      });

      testWidgets(
        'offers manual copying and can recover after clipboard denial ($language)',
        (
          tester,
        ) async {
          final server = _Server();
          final delivery = _Delivery(tester)..clipboardDenied = true;
          await _withSheet(tester, server, (l10n) async {
            await _createPerson(tester, l10n, server);
            final copy = find.widgetWithText(
              OutlinedButton,
              l10n.personCopyLink,
            );
            await _expectLegacyCopyFeedback(
              tester,
              copy,
              language == 'ru'
                  ? 'Не удалось скопировать ссылку. Выделите её выше, чтобы скопировать.'
                  : "Couldn't copy the link. Select it above to copy it.",
            );
            expect(delivery.copied, [_inviteLink]);
            delivery.copied.clear();
            await _tap(tester, copy);
            final payload = _invitePayload(l10n);
            expect(delivery.copied, [payload]);
            _expectOneInvite(server);
            await _expectClipboardDenied(tester, l10n);

            delivery.clipboardDenied = false;
            await _tap(tester, copy);
            expect(delivery.copied, [payload, payload]);
            expect(delivery.shared, isEmpty);
            _expectOneInvite(server);
            await _expectDelivered(tester, l10n, copied);
            expect(_selectableInviteLink(), findsNothing);
          }, language: language);
        },
      );
    }
  });

  for (final (language, oldAction) in [
    ('ru', 'Сохранить без приглашения'),
    ('en', 'Save without inviting'),
  ]) {
    testWidgets(
      'Adding a person has one primary action and no invite controls ($language)',
      (
        tester,
      ) async {
        await _withSheet(tester, _Server(), (l10n) async {
          await _enter(tester, _field(l10n.personCreateName), _name);
          expect(find.text(oldAction), findsNothing);
          expect(_primary, findsOneWidget);
          if (language == 'ru') {
            expect(
              find.widgetWithText(FilledButton, 'Добавить на карту'),
              findsOneWidget,
            );
          }
          expect(_field(l10n.personCreateInviteLabel), findsNothing);
          expect(find.text(l10n.personCreateCopyInvite), findsNothing);
          expect(find.text(l10n.personCreateSendInvite), findsNothing);
        }, language: language);
      },
    );
  }

  for (final atCapacity in [true, false]) {
    testWidgets(
      atCapacity
          ? 'A full map leaves the form editable and allows another create'
          : 'A refused create leaves the form editable and allows another create',
      (tester) async {
        final server = _Server()
          ..firstCreateError = atCapacity
              ? privatePersonLimitError()
              : wireCodeError(1005);
        await _withSheet(tester, server, (l10n) async {
          final name = _field(l10n.personCreateName);
          final note = await _openNote(tester, l10n);
          await _enter(tester, name, _name);
          await _tap(tester, _primary);
          expect(server.names, [_name]);
          expect(server.wire.createdIds, isEmpty);
          expect(_editable(tester, name).controller.text, _name);
          expect(_editable(tester, name).readOnly, isFalse);
          expect(_editable(tester, note).readOnly, isFalse);
          expect(
            tester
                .widget<FilterChip>(
                  find.widgetWithText(FilterChip, _tagName),
                )
                .onSelected,
            isNotNull,
          );
          _expectPersonActions(tester, l10n, enabled: true);
          _expectStatus(
            tester,
            find.text(
              atCapacity
                  ? privatePersonLimitMessage('ru')
                  : l10n.errorGenericAction,
              findRichText: true,
            ),
            TenturaTone.danger,
          );

          await _enter(tester, name, 'Анна');
          await _tap(tester, _primary);
          expect(server.names, [_name, 'Анна']);
          expect(server.wire.createdIds, hasLength(1));
          expect(find.text('Анна теперь на вашей карте'), findsOneWidget);
        });
      },
    );
  }

  testWidgets('An unconfirmed create locks the form and can retry safely', (
    tester,
  ) async {
    final server = _Server()..loseCreateResponse = true;
    final ids = <String>[];
    await _withSheet(tester, server, (l10n) async {
      final name = _field(l10n.personCreateName);
      final note = await _openNote(tester, l10n);
      await _enter(tester, name, _name);
      await _enter(tester, note, _note);
      await _tap(tester, _primary);

      expect(server.names, [_name]);
      expect(ids, isEmpty);
      expect(
        find.text(l10n.personCreateCheckField, findRichText: true),
        findsOneWidget,
      );
      expect(_editable(tester, name).controller.text, _name);
      expect(_editable(tester, name).readOnly, isTrue);
      expect(_editable(tester, note).controller.text, _note);
      expect(
        _editable(tester, note).readOnly,
        isTrue,
        reason:
            'The note is locked while the existence of the person is unknown.',
      );
      expect(
        tester
            .widget<FilterChip>(
              find.widgetWithText(FilterChip, _tagName),
            )
            .onSelected,
        isNull,
      );
      _expectPersonActions(tester, l10n, enabled: false);
      expect(_field(l10n.personCreateInviteLabel), findsNothing);

      expect(tester.widget<FilledButton>(_primary).onPressed, isNotNull);
      await _tap(tester, _primary);
      expect(server.names, [_name]);
      expect(ids, isEmpty);
      expect(server.calls('phantomInviteEnsure'), isEmpty);
      expect(
        find.text(l10n.personCreateCheckField, findRichText: true),
        findsOneWidget,
      );
      expect(_editable(tester, name).readOnly, isTrue);
    }, onPersonCreated: (id) async => ids.add(id));
  });

  for (final rejectNote in [false, true]) {
    testWidgets(
      rejectNote
          ? 'The invite step names both failed writes and retries their original values'
          : 'Retrying a failed tag saves it without writing the person, note or photo again',
      (tester) async {
        final server = _Server()
          ..rejectTags = true
          ..rejectNote = rejectNote;
        await _withSheet(tester, server, (l10n) async {
          await _enter(tester, _field(l10n.personCreateName), _name);
          await _tap(tester, find.widgetWithText(FilterChip, _tagName));
          await _enter(tester, await _openNote(tester, l10n), _note);
          await _chooseAvatarAction(tester, l10n, l10n.personPhotoAdd);
          await _tap(tester, _primary);

          expect(server.names, [_name]);
          final id = server.wire.createdIds.single;
          final initialTags = server.calls('personTagMembersApply');
          expect(initialTags, isNotEmpty);
          for (final tag in initialTags) {
            _expectTagWrite(tag, id);
          }
          expect(find.text(_heading), findsOneWidget);
          final warning = find.textContaining(_tagWord, findRichText: true);
          _expectStatus(tester, warning, TenturaTone.warn);
          if (rejectNote) {
            _expectStatus(
              tester,
              find.textContaining(_noteWord, findRichText: true),
              TenturaTone.warn,
            );
          }
          _expectNoPersonFields(l10n);
          _expectNoteWrite(server.calls('personNoteUpsert').single, id);
          final photo = server.wire.uploads.single;
          expect(photo.variables['subjectPhantomId'], id);
          expect(photo.file, orderedEquals(server.wire.pickedBytes));

          server
            ..rejectTags = false
            ..rejectNote = false;
          await _tap(tester, find.text(_retry));

          expect(server.names, [_name]);
          final retriedTags = server
              .calls('personTagMembersApply')
              .skip(initialTags.length);
          _expectTagWrite(retriedTags.single, id);
          final notes = server.calls('personNoteUpsert');
          expect(notes, hasLength(rejectNote ? 2 : 1));
          _expectNoteWrite(notes.last, id);
          expect(server.wire.uploads, [photo]);
          expect(server.calls('phantomInviteEnsure'), isEmpty);
          expect(warning, findsNothing);
          expect(find.text(_retry), findsNothing);
          expect(find.text(_heading), findsOneWidget);
          _expectNoPersonFields(l10n);
        });
      },
    );
  }

  testWidgets('Retrying a failed photo uses the original photo and person', (
    tester,
  ) async {
    final server = _Server()..rejectPhoto = true;
    await _withSheet(tester, server, (l10n) async {
      await _enter(tester, _field(l10n.personCreateName), _name);
      await _enter(tester, await _openNote(tester, l10n), _note);
      await _chooseAvatarAction(tester, l10n, l10n.personPhotoAdd);
      await _tap(tester, _primary);

      final id = server.wire.createdIds.single;
      final firstUpload = server.wire.uploads.single;
      expect(firstUpload.variables['subjectPhantomId'], id);
      expect(firstUpload.file, orderedEquals(server.wire.pickedBytes));
      _expectNoteWrite(server.calls('personNoteUpsert').single, id);
      expect(find.text(_heading), findsOneWidget);
      final warning = find.textContaining(
        RegExp('фото', caseSensitive: false),
        findRichText: true,
      );
      _expectStatus(tester, warning, TenturaTone.warn);
      _expectNoPersonFields(l10n);

      server.rejectPhoto = false;
      await _tap(tester, find.text(_retry));

      expect(server.names, [_name]);
      expect(server.calls('personNoteUpsert'), hasLength(1));
      expect(server.wire.uploads, hasLength(2));
      expect(server.wire.uploads.last.variables['subjectPhantomId'], id);
      expect(server.wire.uploads.last.file, orderedEquals(firstUpload.file!));
      expect(warning, findsNothing);
      expect(find.text(_heading), findsOneWidget);
      _expectNoPersonFields(l10n);
    });
  });

  testWidgets('The Russian invite step offers an editable personal message', (
    tester,
  ) async {
    final server = _Server();
    await _withSheet(tester, server, (l10n) async {
      await _createPerson(tester, l10n, server);
      expect(find.text(_heading), findsOneWidget);
      expect(
        find.textContaining(RegExp(r'пригласить[^?]*\?', caseSensitive: false)),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          RegExp(
            'уже есть аккаунт|аккаунт уже есть|существующ[а-яё]* аккаунт',
            caseSensitive: false,
          ),
        ),
        findsOneWidget,
      );
      final invite = _editable(tester, _field(l10n.personCreateInviteLabel));
      expect(invite.readOnly, isFalse);
      expect(invite.controller.text, l10n.personCreateInviteText(_name));
      expect(find.widgetWithText(FilledButton, _share), findsOneWidget);
      expect(find.text(_copy), findsOneWidget);
      expect(find.widgetWithText(TextButton, _notNow), findsOneWidget);
      _expectNoPersonFields(l10n);
    });
  });

  testWidgets(
    'The English invite step localizes its actions and save warning',
    (
      tester,
    ) async {
      final server = _Server()..rejectTags = true;
      await _withSheet(tester, server, (l10n) async {
        await _enter(tester, _field(l10n.personCreateName), 'Anna');
        await _tap(tester, find.widgetWithText(FilterChip, _tagName));
        await _tap(tester, _primary);
        expect(server.names, ['Anna']);
        expect(server.calls('personTagMembersApply'), isNotEmpty);
        expect(
          find.textContaining(
            RegExp('Anna.*now on your map', caseSensitive: false),
          ),
          findsOneWidget,
        );
        _expectStatus(
          tester,
          find.textContaining(
            RegExp(r'\btags?\b', caseSensitive: false),
            findRichText: true,
          ),
          TenturaTone.warn,
        );
        for (final label in [
          RegExp(r'^Retry$', caseSensitive: false),
          RegExp('^Copy.*link', caseSensitive: false),
          RegExp(
            r'^(Not now|Maybe later|Skip for now|Later)$',
            caseSensitive: false,
          ),
        ]) {
          expect(find.textContaining(label), findsOneWidget);
        }
        expect(
          find.descendant(
            of: _primary,
            matching: find.textContaining(
              RegExp(r'^(?:Send|Share).*invit|^Invite\b', caseSensitive: false),
            ),
          ),
          findsOneWidget,
        );
      }, language: 'en');
    },
  );

  testWidgets('Copy and share use the edited message and a single invite', (
    tester,
  ) async {
    final server = _Server();
    final delivery = _Delivery(tester);
    await _withSheet(tester, server, (l10n) async {
      await _createPerson(tester, l10n, server);
      expect(find.text(_heading), findsOneWidget);
      expect(server.calls('phantomInviteEnsure'), isEmpty);
      const edited = 'Аня, заходи!';
      await _enter(tester, _field(l10n.personCreateInviteLabel), edited);
      await _tap(tester, find.text(_copy));
      final payload = '$edited\n${inviteShareUri(invitedCode)}';
      expect(delivery.copied, [payload]);
      expect(delivery.shared, isEmpty);
      _expectOneInvite(server);
      expect(find.widgetWithText(FilledButton, _done), findsOneWidget);

      await _tap(tester, find.text(_shareAgain));
      expect(delivery.shared, [payload]);
      _expectOneInvite(server);
      _expectNoPersonFields(l10n);
      await _tap(tester, find.text(_done));
      expect(_sheet, findsNothing);
      _expectOneInvite(server);
    });
  });

  testWidgets(
    'Sharing first includes the prefilled message and reuses the link',
    (
      tester,
    ) async {
      final server = _Server();
      final delivery = _Delivery(tester);
      await _withSheet(tester, server, (l10n) async {
        await _createPerson(tester, l10n, server);
        expect(find.text(_heading), findsOneWidget);
        expect(server.calls('phantomInviteEnsure'), isEmpty);
        await _tap(tester, find.text(_share));
        final payload =
            '${l10n.personCreateInviteText(_name)}\n${inviteShareUri(invitedCode)}';
        expect(delivery.shared, [payload]);
        _expectOneInvite(server);
        expect(find.widgetWithText(FilledButton, _done), findsOneWidget);

        await _tap(tester, find.text(_shareAgain));
        expect(delivery.shared, [payload, payload]);
        expect(delivery.copied, isEmpty);
        _expectOneInvite(server);
        _expectNoPersonFields(l10n);
      });
    },
  );

  for (final (action, retry, description) in [
    (
      _copy,
      false,
      'An invite failure still allows leaving the person on the map',
    ),
    (
      _copy,
      true,
      'Retrying a failed invite copies the link and clears the error',
    ),
    (
      _share,
      true,
      'Retrying a failed invite opens system sharing and clears the error',
    ),
  ]) {
    testWidgets(
      description,
      (tester) async {
        final server = _Server()..rejectNextInvite = true;
        final delivery = _Delivery(tester);
        await _withSheet(tester, server, (l10n) async {
          await _createPerson(tester, l10n, server);
          expect(find.text(_heading), findsOneWidget);
          await _tap(tester, find.text(action));

          _expectOneInvite(server);
          expect(delivery.copied, isEmpty);
          expect(delivery.shared, isEmpty);
          final error = find.text(_inviteError, findRichText: true);
          _expectStatus(tester, error, TenturaTone.danger);
          expect(find.text(_retry), findsOneWidget);
          expect(find.widgetWithText(TextButton, _notNow), findsOneWidget);
          _expectNoPersonFields(l10n);
          if (retry) {
            await _tap(tester, find.text(_retry));
            final invites = server.calls('phantomInviteEnsure');
            expect(invites.map((call) => call.variables['id']), [
              server.wire.createdIds.single,
              server.wire.createdIds.single,
            ]);
            final payload =
                '${l10n.personCreateInviteText(_name)}\n${inviteShareUri(invitedCode)}';
            expect(delivery.copied, action == _copy ? [payload] : isEmpty);
            expect(delivery.shared, action == _share ? [payload] : isEmpty);
            expect(error, findsNothing);
            expect(find.text(_retry), findsNothing);
            expect(find.text(_heading), findsOneWidget);
            expect(find.widgetWithText(FilledButton, _done), findsOneWidget);
            _expectNoPersonFields(l10n);
          } else {
            await _tap(tester, find.text(_notNow));
            expect(_sheet, findsNothing);
            _expectOneInvite(server);
          }
          _expectPersonKept(server);
        });
      },
    );
  }

  testWidgets('A pending create blocks close, scrim, back and Escape', (
    tester,
  ) async {
    final server = _Server()..createResponse = Completer<void>();
    await _withSheet(tester, server, (l10n) async {
      await _enter(tester, _field(l10n.personCreateName), _name);
      try {
        await _tap(tester, _primary);
        expect(server.names, [_name]);
        expect(server.wire.createdIds, isEmpty);
        for (final exit in [
          _Exit.scrim,
          _Exit.back,
          _Exit.escape,
          _Exit.close,
        ]) {
          await _dismiss(tester, exit, busy: true);
          expect(_sheet, findsOneWidget);
          expect(_discard, findsNothing);
        }
      } finally {
        server.createResponse!.complete();
        await _settle(tester);
      }
      expect(find.text(_heading), findsOneWidget);
    });
  });

  for (final exit in [_Exit.close, _Exit.scrim, _Exit.back, _Exit.escape]) {
    testWidgets('A typed name asks before discarding via ${exit.label}', (
      tester,
    ) async {
      final server = _Server();
      await _withSheet(tester, server, (l10n) async {
        final name = _field(l10n.personCreateName);
        await _enter(tester, name, _name);
        await _dismiss(tester, exit);
        expect(_discard, findsOneWidget);
        await _tap(tester, find.text(l10n.composerDiscardKeepEditing));
        expect(_discard, findsNothing);
        expect(_editable(tester, name).controller.text, _name);
        await _dismiss(tester, exit);
        expect(_discard, findsOneWidget);
        await _tap(tester, find.text(l10n.composerDiscardConfirm));
        expect(_sheet, findsNothing);
        expect(server.names, isEmpty);
      });
    });
  }

  for (final input in ['a note', 'a tag', 'a photo', 'an emoji']) {
    testWidgets('A draft containing only $input asks before discarding', (
      tester,
    ) async {
      final server = _Server();
      await _withSheet(tester, server, (l10n) async {
        switch (input) {
          case 'a note':
            await _enter(tester, await _openNote(tester, l10n), _note);
          case 'a tag':
            await _tap(tester, find.widgetWithText(FilterChip, _tagName));
          case 'a photo':
            await _chooseAvatarAction(tester, l10n, l10n.personPhotoAdd);
          case 'an emoji':
            SharedPreferences.setMockInitialValues({});
            await _chooseAvatarAction(
              tester,
              l10n,
              l10n.composerEmojiButtonTooltip,
            );
            await _tap(tester, find.text('😀', findRichText: true).first);
            expect(find.text('😀'), findsOneWidget);
        }
        await _dismiss(tester, _Exit.escape);
        expect(_discard, findsOneWidget);
        expect(server.names, isEmpty);
      });
    });
  }

  testWidgets('Closing an untouched form needs no discard confirmation', (
    tester,
  ) async {
    final server = _Server();
    await _withSheet(tester, server, (_) async {
      await _dismiss(tester, _Exit.close);
      expect(_sheet, findsNothing);
      expect(_discard, findsNothing);
      expect(server.names, isEmpty);
    });
  });

  for (final exit in [
    _Exit.notNow,
    _Exit.close,
    _Exit.scrim,
    _Exit.back,
    _Exit.escape,
  ]) {
    testWidgets(
      'Leaving the invite step via ${exit.label} keeps the person without inviting',
      (
        tester,
      ) async {
        final server = _Server();
        await _withSheet(tester, server, (l10n) async {
          await _createPerson(tester, l10n, server);
          expect(find.text(_heading), findsOneWidget);
          await _enter(
            tester,
            _field(l10n.personCreateInviteLabel),
            'Другой текст',
          );
          await _dismiss(tester, exit);
          expect(_sheet, findsNothing);
          expect(_discard, findsNothing);
          expect(server.calls('phantomInviteEnsure'), isEmpty);
          _expectPersonKept(server);
        });
      },
    );
  }

  testWidgets(
    'The saved heading receives focus and is announced from the top',
    (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final server = _Server();
      await _withSheet(tester, server, (l10n) async {
        final name = _field(l10n.personCreateName);
        final note = await _openNote(tester, l10n);
        await _enter(tester, name, _name);
        tester.view.viewInsets = const FakeViewPadding(bottom: 230);
        await _settle(tester);
        expect(_editable(tester, name).focusNode.hasFocus, isTrue);
        expect(tester.testTextInput.hasAnyClients, isTrue);
        await tester.ensureVisible(note);
        await _settle(tester);
        final beforeScroll = _scrollAround(name);
        expect(
          tester.state<ScrollableState>(beforeScroll).position.pixels,
          greaterThan(0),
        );
        await _tap(tester, _primary);
        tester.view.resetViewInsets();
        await _settle(tester);

        expect(server.names, [_name]);
        final heading = find.text(_heading);
        expect(heading.hitTestable(), findsOneWidget);
        expect(tester.testTextInput.hasAnyClients, isFalse);
        expect(Focus.maybeOf(tester.element(heading))?.hasPrimaryFocus, isTrue);
        final announcement = tester.getSemantics(heading).getSemanticsData();
        expect(announcement.label, contains(_name));
        expect(announcement.flagsCollection.isLiveRegion, isTrue);
        final scrollables = tester.stateList<ScrollableState>(
          find.descendant(of: _sheet, matching: find.byType(Scrollable)),
        );
        for (final scrollable in scrollables) {
          if (scrollable.context.findAncestorWidgetOfExactType<TextField>() ==
              null) {
            expect(
              scrollable.position.pixels,
              0,
              reason: 'Sheet starts at the top',
            );
          }
        }
      });
    },
  );
}

Finder get _primary =>
    find.descendant(of: _sheet, matching: find.byType(FilledButton));

String get _inviteLink => inviteShareUri(invitedCode).toString();

String _invitePayload(L10n l10n) =>
    '${l10n.personCreateInviteText(_name)}\n$_inviteLink';

Finder _inviteStatus(TenturaTone tone) => find.descendant(
  of: _sheet,
  matching: find.byWidgetPredicate(
    (widget) => widget is TenturaStatusText && widget.tone == tone,
    description: 'inline ${tone.name} status',
  ),
);

Finder _selectableInviteLink() => find.byWidgetPredicate(
  (widget) =>
      widget is SelectableText &&
      (widget.data ?? widget.textSpan?.toPlainText() ?? '').contains(
        _inviteLink,
      ),
  description: 'selectable invite link $_inviteLink',
);

Future<void> _expectDelivered(
  WidgetTester tester,
  L10n l10n,
  String confirmation,
) async {
  final status = find.descendant(
    of: _inviteStatus(TenturaTone.good),
    matching: find.textContaining(confirmation, findRichText: true),
  );
  expect(status, findsOneWidget);
  await tester.ensureVisible(status);
  await _settle(tester);
  expect(status.hitTestable(), findsOneWidget);
  final done = find.widgetWithText(FilledButton, l10n.personCreateDone);
  expect(done.hitTestable(), findsOneWidget);
  expect(tester.widget<FilledButton>(done).onPressed, isNotNull);
  final sendAgain = find.widgetWithText(
    OutlinedButton,
    l10n.personCreateSendAgain,
  );
  expect(sendAgain.hitTestable(), findsOneWidget);
  expect(tester.widget<OutlinedButton>(sendAgain).onPressed, isNotNull);
  expect(find.text(l10n.personCopyLink), findsNothing);
  expect(find.text(l10n.personCreateNotNow), findsNothing);
  expect(_inviteStatus(TenturaTone.danger), findsNothing);
}

Future<void> _expectClipboardDenied(WidgetTester tester, L10n l10n) async {
  final copyProblem = l10n.localeName == 'ru'
      ? RegExp('буфер|скопировать|вручную', caseSensitive: false)
      : RegExp('clipboard|copy', caseSensitive: false);
  final error = find.descendant(
    of: _inviteStatus(TenturaTone.danger),
    matching: find.textContaining(copyProblem, findRichText: true),
  );
  expect(error, findsOneWidget);
  await tester.ensureVisible(error);
  await _settle(tester);
  expect(error.hitTestable(), findsOneWidget);
  expect(find.text(l10n.personCreateInviteFailed(_name)), findsNothing);
  final selectable = _selectableInviteLink();
  expect(selectable, findsOneWidget);
  await tester.ensureVisible(selectable);
  await _settle(tester);
  expect(selectable.hitTestable(), findsOneWidget);
  expect(
    find.widgetWithText(FilledButton, l10n.personCreateSendInvite),
    findsOneWidget,
  );
  expect(find.text(l10n.personCreateDone), findsNothing);
  expect(_inviteStatus(TenturaTone.good), findsNothing);
  final copy = find.widgetWithText(OutlinedButton, l10n.personCopyLink);
  expect(tester.widget<OutlinedButton>(copy).onPressed, isNotNull);
}

Future<void> _expectLegacyCopyFeedback(
  WidgetTester tester,
  Finder anchor,
  String feedback,
) async {
  final context = tester.element(anchor);
  await copyShareLink(context, link: _inviteLink);
  await _settle(tester);
  final snackbar = find.descendant(
    of: find.byType(SnackBar),
    matching: find.text(feedback, findRichText: true),
  );
  expect(snackbar.hitTestable(), findsOneWidget);
  ScaffoldMessenger.of(context).removeCurrentSnackBar();
  await _settle(tester);
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
  description: 'field labelled "$label"',
);

EditableText _editable(WidgetTester tester, Finder field) =>
    tester.widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );

Finder _scrollAround(Finder field) =>
    find.ancestor(of: field, matching: find.byType(Scrollable));

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 40),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 3),
  );
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder);
  await _settle(tester);
}

Future<void> _enter(WidgetTester tester, Finder field, String text) async {
  expect(field, findsOneWidget);
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  await _settle(tester);
}

Future<void> _createPerson(
  WidgetTester tester,
  L10n l10n,
  _Server server,
) async {
  await _enter(tester, _field(l10n.personCreateName), _name);
  await _tap(tester, _primary);
  expect(server.names, [_name]);
  expect(server.wire.createdIds, hasLength(1));
}

void _expectNoPersonFields(L10n l10n) {
  expect(_field(l10n.personCreateName), findsNothing);
  expect(_field(l10n.personNoteLabel), findsNothing);
  expect(find.byTooltip(l10n.personCreateAvatar), findsNothing);
  for (final label in [
    l10n.personCreateNote,
    l10n.personCreateImportContacts,
    l10n.composerEmojiButtonTooltip,
    l10n.personPhotoAdd,
    l10n.personPhotoChange,
    l10n.constellationTagsSection,
    _tagName,
  ]) {
    expect(find.text(label), findsNothing);
  }
}

void _expectPersonActions(
  WidgetTester tester,
  L10n l10n, {
  required bool enabled,
}) {
  expect(
    tester.widget<PopupMenuButton<dynamic>>(_avatarMenu(l10n)).enabled,
    enabled,
  );
  final import = find.widgetWithText(
    TextButton,
    l10n.personCreateImportContacts,
  );
  expect(tester.widget<TextButton>(import).onPressed != null, enabled);
}

Finder _avatarMenu(L10n l10n) => find.byWidgetPredicate(
  (widget) =>
      widget is PopupMenuButton<dynamic> &&
      widget.tooltip == l10n.personCreateAvatar,
);

Future<void> _chooseAvatarAction(
  WidgetTester tester,
  L10n l10n,
  String label,
) async {
  await _tap(tester, _avatarMenu(l10n));
  await _tap(tester, find.text(label));
}

Future<Finder> _openNote(WidgetTester tester, L10n l10n) async {
  await _tap(tester, find.text(l10n.personCreateNote));
  return _field(l10n.personNoteLabel);
}

void _expectStatus(WidgetTester tester, Finder text, TenturaTone tone) {
  expect(text, findsOneWidget);
  final status = find.ancestor(
    of: text,
    matching: find.byType(TenturaStatusText),
  );
  expect(tester.widget<TenturaStatusText>(status).tone, tone);
  expect(
    find.ancestor(
      of: text,
      matching: find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.liveRegion == true,
      ),
    ),
    findsWidgets,
  );
}

void _expectOneInvite(_Server server) {
  expect(
    server.calls('phantomInviteEnsure').map((call) => call.variables['id']),
    [server.wire.createdIds.single],
  );
}

void _expectPersonKept(_Server server) {
  expect(server.names, [_name]);
  expect(server.wire.createdIds, hasLength(1));
  expect(server.calls('phantomDelete'), isEmpty);
  expect(server.calls('phantomRemove'), isEmpty);
  expect(server.calls('phantomRequestRemoval'), isEmpty);
}

void _expectTagWrite(AvatarWireCall call, String id) {
  final ops = call.variables['ops']! as List<Object?>;
  expect(
    ops.single,
    allOf(
      containsPair('tagId', _tagId),
      containsPair('personId', id),
      containsPair('op', 'add'),
    ),
  );
}

void _expectNoteWrite(AvatarWireCall call, String id) {
  expect(call.variables, containsPair('subjectPhantomId', id));
  expect(call.variables, containsPair('body', _note));
}

enum _Exit {
  notNow('Not now'),
  close('the close button'),
  scrim('the scrim'),
  back('system back'),
  escape('Escape');

  const _Exit(this.label);
  final String label;
}

Future<void> _dismiss(
  WidgetTester tester,
  _Exit exit, {
  bool busy = false,
}) async {
  switch (exit) {
    case _Exit.notNow:
      await _tap(tester, find.text(_notNow));
    case _Exit.close:
      final close = find.descendant(
        of: _sheet,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Icon &&
              [
                Icons.close,
                Icons.close_outlined,
                Icons.close_rounded,
                Icons.close_sharp,
              ].contains(widget.icon),
          description: 'close icon',
        ),
      );
      expect(close, findsOneWidget);
      await tester.tap(close, warnIfMissed: !busy);
    case _Exit.scrim:
      final bounds = tester.getRect(_sheet);
      expect(bounds.top, greaterThan(0), reason: 'the scrim must be exposed');
      await tester.tapAt(Offset(bounds.center.dx, bounds.top / 2));
    case _Exit.back:
      await tester.binding.handlePopRoute();
    case _Exit.escape:
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  }
  await _settle(tester);
}

Future<void> _withSheet(
  WidgetTester tester,
  _Server server,
  Future<void> Function(L10n) exercise, {
  String language = 'ru',
  Object? initialName = omittedInitialName,
  Future<void> Function(String)? onPersonCreated,
  Future<void> Function()? onSaved,
  NetworkReachability? reachability,
  void Function(http.BaseRequest)? beforeRequest,
}) async {
  final open = bindAddPerson(
    initialName: initialName,
    onPersonCreated: onPersonCreated,
    onSaved: onSaved,
    position: const ConstellationAnchorPosition(
      xUnits: 1,
      yUnits: 1,
      coordinateSpaceVersion: 1,
    ),
    onImportContacts: (_) async {},
  );
  await usePhoneSurface(tester);
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = kPhoneSurface
    ..padding = const FakeViewPadding(top: 20);
  addTearDown(tester.view.reset);
  await server.wire.run(
    (remote) async {
      final realtime = buildTestRealtimeSync();
      final logger = Logger.detached('AddPersonSheetLifecycle');
      final tags = PeopleTagsCase(
        PeopleTagsRepository(remote),
        realtime.case_,
        env: const Env(),
        logger: logger,
      );
      final services = GetIt.I
        ..pushNewScope()
        ..registerSingleton<Logger>(logger)
        ..registerSingleton<RemoteApiService>(remote)
        ..registerSingleton<ImageRepository>(_Gallery(server.wire))
        ..registerSingleton<PeopleTagsCase>(tags)
        ..registerSingleton<PhantomRepositoryPort>(PhantomRepository(remote))
        ..registerSingleton<PersonNoteRepositoryPort>(
          PersonNoteRepository(remote),
        );
      if (reachability != null) {
        services
          ..registerSingleton<NetworkReachability>(reachability)
          ..registerSingleton<NetworkReachabilityPort>(reachability);
      }
      addTearDown(() async {
        await services.popScope();
        await tags.dispose();
        await realtime.port.dispose();
      });
      try {
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(language),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => unawaited(
                    open(context),
                  ),
                  child: const Text(_open),
                ),
              ),
            ),
          ),
        );
        final launcher = find.text(_open);
        final l10n = L10n.of(tester.element(launcher))!;
        await _tap(tester, launcher);
        await exercise(l10n);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
    beforeRequest: beforeRequest,
    reachability: reachability,
  );
  await tester.pump(Duration.zero);
}

final class _Delivery {
  _Delivery(
    WidgetTester tester, {
    String shareResponse = 'dev.fluttercommunity.plus/share/success',
    bool shareDenied = false,
  }) {
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add(
            (call.arguments as Map<Object?, Object?>)['text']! as String,
          );
          if (clipboardDenied) {
            throw PlatformException(code: 'clipboard-denied');
          }
        }
        return null;
      })
      ..setMockMethodCallHandler(_shareChannel, (call) async {
        expect(call.method, 'share');
        shared.add(
          (call.arguments as Map<Object?, Object?>)['text']! as String,
        );
        if (shareDenied) throw PlatformException(code: 'share-unavailable');
        return shareResponse;
      });
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(SystemChannels.platform, null)
        ..setMockMethodCallHandler(_shareChannel, null);
    });
  }

  static const _shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
  bool clipboardDenied = false;
  final copied = <String>[];
  final shared = <String>[];
}

final class _Gallery extends ImageRepository {
  _Gallery(this.wire);

  final PrivateAvatarWire wire;

  @override
  Future<ImagePicked?> pickImage() async => ImagePicked(
    bytes: Uint8List.fromList(wire.pickedBytes),
    fileName: 'portrait.jpg',
  );
}

final class _Server {
  late final wire = PrivateAvatarWire(responseFor: _respond, errorFor: _error);
  Map<String, Object?>? firstCreateError;
  bool loseCreateResponse = false;
  bool rejectTags = false;
  bool rejectNote = false;
  bool rejectPhoto = false;
  bool rejectNextInvite = false;
  Completer<void>? createResponse;

  List<AvatarWireCall> calls(String field) =>
      wire.calls.where((call) => call.field == field).toList();

  Iterable<Object?> get names =>
      calls('phantomCreate').map((call) => call.variables['name']);

  Map<String, Object?>? _error(AvatarWireCall call) {
    switch (call.field) {
      case 'phantomCreate' when names.length == 1:
        return firstCreateError;
      case 'personTagMembersApply' when rejectTags:
        return wireCodeError(1005);
      case 'phantomInviteEnsure' when rejectNextInvite:
        rejectNextInvite = false;
        return wireCodeError(1005);
      default:
        return null;
    }
  }

  Future<Object?> _respond(AvatarWireCall call) async {
    switch (call.field) {
      case 'phantomCreate':
        await createResponse?.future;
        if (loseCreateResponse) {
          throw http.ClientException('Create response lost');
        }
        return null;
      case 'personTags':
        return [
          {
            '__typename': 'v2_PersonTag',
            'id': _tagId,
            'name': _tagName,
            'glyph': 'Д',
            'color': 2,
            'ord': 0,
            'count': 0,
            'countOffField': 0,
          },
        ];
      case 'personTagMemberships':
      case 'personAutoTags':
        return <Object>[];
      case 'personTagMembersApply':
        return true;
      case 'personNoteUpsert':
        return !rejectNote;
      case 'personPrivateAvatarUpload' when rejectPhoto:
        return false;
      default:
        return null;
    }
  }
}
