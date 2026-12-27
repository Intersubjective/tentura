@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/components/server_image_provider.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/port/beacon_image_port.dart';
import 'package:tentura/features/constellation/data/repository/constellation_field_search_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_search_case.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_app_bar.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_field_search_layout.dart';
import 'package:tentura/features/graph/ui/widget/graph_person_context_panel.dart';
import 'package:tentura/features/phantoms/data/repository/person_note_repository.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/person_note_repository_port.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/person_notes_block.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/features/phantoms/ui/widget/private_person_avatar.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/env.dart';

import '../../../integration_test/support/add_person_sheet_controls.dart';
import '../../support/avatar_rating_paints.dart';
import '../../support/constellation_composer_screen_harness.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/fake_clock_port.dart';
import '../../support/fake_wake_up_port.dart';
import '../../support/phone_surface.dart';
import '../../support/test_realtime_sync.dart';
import '../constellation/fixtures/constellation_reference_fixture.dart';
import 'fixtures/private_avatar_wire.dart';
import 'fixtures/rejected_private_photo.dart';

const _en = Locale('en');
const _ru = Locale('ru');
const _privateWord = 'phantom|фантом';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Rejecting a private photo pick', () {
    final l10n = lookupL10n(_ru);
    for (final rejected in RejectedPrivatePhoto.values) {
      testWidgets(
        'the person panel keeps the saved photo after picking ${rejected.description}',
        (tester) async {
          final wire = PrivateAvatarWire(
            savedAvatars: [accountHolderId],
            pickedImage: rejected.pick,
            uploadError: wireRejectsInvalidJpeg(rejected),
          );
          await _withField(tester, wire, _ru, (_) async {
            final panel = await _openPanel(tester, accountHolderId, 'Anna');
            final avatar = _in(panel, find.byType(PrivatePersonAvatar));
            final objectKey = wire.objectKeyFor(accountHolderId);
            expect(
              tester.widget<PrivatePersonAvatar>(avatar).objectKey,
              objectKey,
            );
            _expectPrivatePhoto(panel, wire, accountHolderId);
            await _press(
              tester,
              _expectPhotoControl(tester, panel, _ru, _PhotoAction.change),
            );
            await pumpPrivatePhotoFeedback(tester);

            expect(wire.picks, 1);
            expect(
              tester.widget<PrivatePersonAvatar>(avatar).objectKey,
              objectKey,
            );
            _expectPrivatePhoto(panel, wire, accountHolderId);
            _expectPhotoControl(tester, panel, _ru, _PhotoAction.remove);
            expect(tester.takeException(), isNull);
            expect(
              {
                'snack messages': privatePhotoSnackMessages(tester, l10n),
                'photo mutations': wire.calls
                    .where(
                      (call) =>
                          call.isMutation &&
                          call.field.startsWith('personPrivateAvatar'),
                    )
                    .map((call) => call.field)
                    .toList(),
              },
              {
                'snack messages': [
                  localizedPrivatePhotoError(_ru, size: rejected.isSizeError),
                ],
                'photo mutations': isEmpty,
              },
            );
          });
        },
        timeout: const Timeout(Duration(seconds: 45)),
      );
    }

    for (final rejected in RejectedPrivatePhoto.values.where(
      (pick) => pick != RejectedPrivatePhoto.corruptJpeg,
    )) {
      for (final hasDraftPhoto in [false, true]) {
        testWidgets(
          'the Add person form keeps ${hasDraftPhoto ? 'its original preview' : 'the preview empty'} after picking ${rejected.description}',
          (tester) async {
            final wire = PrivateAvatarWire(
              pickedImage: hasDraftPhoto ? validPrivatePhoto : rejected.pick,
              uploadErrorFor: (call) =>
                  listEquals(call.file, rejected.pick.bytes)
                  ? wireRejectsInvalidJpeg(rejected)
                  : null,
            );
            await _withField(tester, wire, _ru, (_) async {
              final controls = await _openAddPerson(tester, _ru, name: 'Sam');
              expect(_in(controls, find.text('SA')), findsOneWidget);
              final preview = _in(controls, find.byType(Image));
              if (hasDraftPhoto) {
                await _chooseDraftPhoto(
                  tester,
                  controls,
                  _ru,
                  _PhotoAction.add,
                );
                expect(preview, findsOneWidget);
                wire.chooseNextPhoto(rejected.pick);
              } else {
                expect(preview, findsNothing);
              }

              final action = hasDraftPhoto
                  ? _PhotoAction.change
                  : _PhotoAction.add;
              await _chooseDraftPhoto(tester, controls, _ru, action);
              await pumpPrivatePhotoFeedback(tester);
              final invalidPickSnack = privatePhotoSnackMessages(tester, l10n);
              final previews = tester.widgetList<Image>(preview).map((widget) {
                final provider = widget.image;
                return provider is MemoryImage &&
                    listEquals(provider.bytes, validPrivatePhoto.bytes);
              }).toList();
              final enabledPhotoButtons = tester
                  .widgetList<PopupMenuButton<dynamic>>(
                    _avatarMenu(controls, _ru),
                  )
                  .where((button) => button.enabled)
                  .length;
              final pickException = tester.takeException();
              final prematureUploads = wire.uploads.length;

              await _press(tester, addPersonAction('ru'));
              await pumpPrivatePhotoFeedback(tester);
              expect(personAddedHeading('ru', 'Sam'), findsOneWidget);
              await _tap(tester, skipPersonInvite('ru'));
              expect(wire.picks, hasDraftPhoto ? 2 : 1);
              expect(wire.createdIds, hasLength(1));
              expect(
                {
                  'snack messages': invalidPickSnack,
                  'previews of the original photo': previews,
                  'enabled photo buttons': enabledPhotoButtons,
                  'uploads before Save': prematureUploads,
                  'photo uploaded by Save': wire.uploads
                      .map((call) => isValidPrivatePhotoUpload(call.file))
                      .toList(),
                  'exception while picking': pickException,
                },
                {
                  'snack messages': [
                    localizedPrivatePhotoError(_ru, size: rejected.isSizeError),
                  ],
                  'previews of the original photo': hasDraftPhoto
                      ? [true]
                      : <bool>[],
                  'enabled photo buttons': 1,
                  'uploads before Save': 0,
                  'photo uploaded by Save': hasDraftPhoto ? [true] : <bool>[],
                  'exception while picking': null,
                },
              );
            });
          },
          tags: const ['add-person-lifecycle'],
          timeout: const Timeout(Duration(seconds: 45)),
        );
      }
    }
  });

  // The PostgreSQL signup scenario exports the account panel responses.
  final signupWirePath =
      Platform.environment['TENTURA_SIGNUP_PRIVATE_DETAILS_WIRE'] ??
      'test/features/phantoms/fixtures/invited_account_private_details.json';
  testWidgets(
    'a newly joined account shows the private photo and only the saved note',
    (tester) async {
      final replay =
          jsonDecode(File(signupWirePath).readAsStringSync())
              as Map<String, Object?>;
      final peer = replay['peer']! as Map<String, Object?>;
      final account = peer['id']! as String;
      final name = peer['displayName']! as String;
      final key = peer['privateAvatarObjectKey']! as String;
      final noteReply = replay['note']! as Map<String, Object?>;
      final noteData = noteReply['data']! as Map<String, Object?>;
      final wire = PrivateAvatarWire(
        contacts: {account: name},
        replayedAvatar: (
          id: account,
          objectKey: key,
          bytes: base64Decode(replay['photo']! as String),
        ),
        responseFor: (call) {
          if (call.field != 'personNote') return null;
          expect(call.path, '/api/v2/graphql');
          expect(call.variables['subjectUserId'], account);
          expect(call.variables['subjectPhantomId'], isNull);
          return noteData['personNote'];
        },
      );
      await _withField(tester, wire, _ru, (_) async {
        await _tap(tester, _node(account));
        final panel = find.byType(GraphPersonContextPanel);
        expect(_in(panel, find.text(name)), findsOneWidget);
        expect(
          _in(
            panel,
            find.byWidgetPredicate(
              (widget) =>
                  widget is PrivatePersonAvatar && widget.objectKey == key,
            ),
          ),
          findsOneWidget,
        );
        _expectPrivatePhoto(panel, wire, account);
        expect(
          wire.downloads.map((url) => url.queryParameters['objectKey']),
          contains(key),
        );
        final notes = _in(panel, find.byType(PersonNotesBlock));
        expect(_in(notes, find.text('kiwi1354merge note')), findsOneWidget);
        expect(_in(notes, find.text('18/4000')), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(
          _in(notes, find.text('0/4000')),
          findsNothing,
          reason: 'The saved note should be the only note field shown.',
        );
      });
    },
  );

  group('Private avatar display and caching', () {
    testWidgets('the Field and the person panel share one photo download', (
      tester,
    ) async {
      final wire = PrivateAvatarWire(savedAvatars: [accountHolderId]);
      await _withField(tester, wire, _ru, (_) async {
        final node = _node(accountHolderId);
        expect(_seededImage(node, wire), findsOneWidget);
        final panel = await _openPanel(tester, accountHolderId, 'Anna');
        expect(_seededImage(panel, wire), findsOneWidget);
        expect(_seededImage(node, wire), findsOneWidget);
        expect(_photoDownloads(wire), hasLength(1));
      });
    });

    testWidgets(
      'person panels show public and private photos without avatar rating marks',
      (
        tester,
      ) async {
        final wire = PrivateAvatarWire(savedAvatars: [accountHolderId]);
        await _withField(tester, wire, _ru, (_) async {
          await _tap(tester, _node(otherAccountHolderId));
          final publicPanel = find.byType(GraphPersonContextPanel);
          expect(_in(publicPanel, find.text('Alex')), findsOneWidget);
          expect(
            _publicPhoto(publicPanel, wire, otherAccountHolderId),
            findsOneWidget,
          );
          final publicAvatar = _in(
            publicPanel,
            avatarFor(otherAccountHolderId),
          );
          final publicPaints = avatarRatingPaints(tester, publicAvatar);
          await _tap(
            tester,
            find.byKey(TestIds.key(TestIds.graphPersonContextClose)),
          );
          // Dismissal keeps Alex centred; bring Anna back into tap range.
          await _tap(
            tester,
            find.byKey(TestIds.key(TestIds.constellationFitAll)),
          );

          final panel = await _openPanel(tester, accountHolderId, 'Anna');
          final photo = _seededImage(panel, wire);
          final avatar = _in(panel, avatarFor(accountHolderId));
          expect(photo, findsOneWidget);
          expect(avatar, findsOneWidget);
          expect(
            tester.getRect(avatar).overlaps(tester.getRect(photo)),
            isTrue,
          );
          expect(
            {
              'public avatar': publicPaints,
              'private avatar': avatarRatingPaints(tester, avatar),
            },
            {'public avatar': <String>{}, 'private avatar': <String>{}},
          );
        });
      },
    );

    testWidgets(
      'a Field node shows its private photo without avatar rating marks',
      (
        tester,
      ) async {
        final wire = PrivateAvatarWire(savedAvatars: [accountHolderId]);
        await _withField(tester, wire, _en, (_) async {
          final node = _node(accountHolderId);
          final photo = _seededImage(node, wire);
          expect(photo, findsOneWidget);
          expect(tester.getRect(node).overlaps(tester.getRect(photo)), isTrue);
          expect(avatarRatingPaints(tester, node), isEmpty);
        });
      },
    );

    testWidgets('a remounted avatar uses the photo it already downloaded', (
      tester,
    ) async {
      final wire = PrivateAvatarWire(savedAvatars: [accountHolderId]);
      await _withAvatar(tester, wire, () async {
        await _mountAvatar(tester, wire);
        expect(
          _seededImage(find.byType(PrivatePersonAvatar), wire),
          findsOneWidget,
        );
        expect(_photoDownloads(wire), hasLength(1));
        await _unmountAvatar(tester);
        await _mountAvatar(tester, wire);
        expect(
          _seededImage(find.byType(PrivatePersonAvatar), wire),
          findsOneWidget,
        );
        expect(_photoDownloads(wire), hasLength(1));
      });
    });

    testWidgets(
      'a missing photo is retried and the successful retry is reused',
      (
        tester,
      ) async {
        final wire = _DelayedPhotoWire();
        await _withAvatar(tester, wire, () async {
          await _mountAvatar(tester, wire);
          expect(wire.attempts, 1);
          expect(find.byKey(_fallbackKey), findsOneWidget);
          expect(
            _seededImage(find.byType(PrivatePersonAvatar), wire),
            findsNothing,
          );
          await _unmountAvatar(tester);

          wire.available = true;
          await _mountAvatar(tester, wire);
          expect(wire.attempts, 2);
          expect(
            _seededImage(find.byType(PrivatePersonAvatar), wire),
            findsOneWidget,
          );
          await _unmountAvatar(tester);
          await _mountAvatar(tester, wire);
          expect(
            _seededImage(find.byType(PrivatePersonAvatar), wire),
            findsOneWidget,
          );
          expect(wire.attempts, 2);
        });
      },
    );

    testWidgets('the photo decode width follows the screen pixel ratio', (
      tester,
    ) async {
      final wire = PrivateAvatarWire(savedAvatars: [accountHolderId]);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _withAvatar(tester, wire, () async {
        final widths = <int?>[];
        for (final ratio in [1.0, 3.0]) {
          tester.view.devicePixelRatio = ratio;
          await _mountAvatar(tester, wire);
          final image = tester.widget<Image>(
            _seededImage(find.byType(PrivatePersonAvatar), wire),
          );
          expect(image.image, isA<ResizeImage>());
          widths.add((image.image as ResizeImage).width);
        }
        expect(widths, [_avatarSize.ceil(), (_avatarSize * 3).ceil()]);
      });
    });
  });

  group('Private avatar authorization', () {
    for (final method in ['GET', 'DELETE']) {
      testWidgets(
        'the photo endpoint requires the expected bearer for $method',
        (
          tester,
        ) async {
          final wire = PrivateAvatarWire(savedAvatars: [accountHolderId]);
          await wire.run((_) async {
            final url = Uri.parse(kServerName).replace(
              path: '/api/v2/private-avatars',
              queryParameters: {
                'objectKey': wire.objectKeyFor(accountHolderId),
              },
            );
            Future<http.Response> request(String? authorization) {
              final headers = {'Authorization': ?authorization};
              return method == 'GET'
                  ? http.get(url, headers: headers)
                  : http.delete(url, headers: headers);
            }

            final absent = await request(null);
            final invalid = await request('Bearer other-token');
            final valid = await request('Bearer test-token');
            final successStatus = method == 'GET'
                ? HttpStatus.ok
                : HttpStatus.noContent;
            expect(
              [absent.statusCode, invalid.statusCode, valid.statusCode],
              [HttpStatus.unauthorized, HttpStatus.unauthorized, successStatus],
            );
            expect(absent.bodyBytes, isEmpty);
            expect(invalid.bodyBytes, isEmpty);
            if (method == 'GET') {
              expect(valid.bodyBytes, wire.expectedPhotoBytes(accountHolderId));
            }
          });
        },
      );
    }

    testWidgets('a photo request without authorization shows the fallback', (
      tester,
    ) async {
      final wire = PrivateAvatarWire(savedAvatars: [accountHolderId]);
      var stripped = 0;
      await _withAvatar(
        tester,
        wire,
        () async {
          await _mountAvatar(tester, wire);
          expect(stripped, 1);
          expect(find.byKey(_fallbackKey), findsOneWidget);
          expect(
            _seededImage(find.byType(PrivatePersonAvatar), wire),
            findsNothing,
          );
        },
        beforeRequest: (request) {
          if (request.method == 'GET' &&
              wire.isPrivateUrl(request.url, accountHolderId)) {
            expect(
              request.headers.remove('authorization'),
              'Bearer test-token',
            );
            stripped++;
          }
        },
      );
    });
  });

  for (final (id, name, description) in const [
    (accountHolderId, 'Anna', 'a person with an account'),
    (accountlessId, accountlessName, 'an existing person without an account'),
  ]) {
    testWidgets(
      'the panel for $description shows the uploaded photo on the panel and Field',
      (
        tester,
      ) async {
        final refresh = id == accountlessId ? _PostWriteFieldReply() : null;
        final wire = PrivateAvatarWire(
          pauseUploadResponse: true,
          responseFor: refresh?.respond,
        );
        await _withField(tester, wire, _ru, (field) async {
          final panel = await _openPanel(tester, id, name);
          if (id == accountHolderId) {
            expect(_publicPhoto(panel, wire, id), findsOneWidget);
          } else {
            expect(_in(_node(id), find.text(accountlessEmoji)), findsOneWidget);
            _expectMappedAccountlessFlag(wire, field.cubit, false);
          }

          // Pause the actual HTTP reply so the picker result alone cannot
          // satisfy the assertion that a server photo is shown.
          try {
            final controls = await _openPanelPhotoControls(tester, panel, id);
            expect(
              _photoControl(controls, _ru, _PhotoAction.remove),
              findsNothing,
              reason: 'There is no private photo to remove',
            );
            final add = _expectPhotoControl(
              tester,
              controls,
              _ru,
              _PhotoAction.add,
            );
            await _press(tester, add);
            for (var i = 0; i < 10 && wire.uploads.isEmpty; i++) {
              await tester.pump(const Duration(milliseconds: 50));
            }
            _expectUpload(wire, id);
            expect(
              wire.createdIds,
              isEmpty,
              reason: 'The selected entry already exists',
            );
            expect(wire.downloads, isEmpty);
          } finally {
            wire.releaseUploadResponse();
          }
          await _settle(tester);
          if (refresh != null) await refresh.finish(tester);
          _expectPrivatePhoto(panel, wire, id);
          _expectPrivatePhoto(_node(id), wire, id);
          final controls = await _openPanelPhotoControls(tester, panel, id);
          _expectPhotoControl(tester, controls, _ru, _PhotoAction.remove);
          _expectPhotoControl(tester, controls, _ru, _PhotoAction.change);
          if (id == accountlessId) await _dismissAvatarMenu(tester);
          _expectPublicCopy(panel);
          if (id == accountHolderId) {
            expect(_publicPhoto(panel, wire, id), findsNothing);
            expect(_publicPhoto(_node(id), wire, id), findsNothing);
          } else {
            expect(_in(panel, find.text(accountlessEmoji)), findsNothing);
            expect(_in(_node(id), find.text(accountlessEmoji)), findsNothing);
            await field.notifyPersonChange(id, RealtimeOperation.update);
            _expectMappedAccountlessFlag(wire, field.cubit, true);
            _expectPrivatePhoto(_node(id), wire, id);
          }
        });
      },
    );
  }

  for (final withInvite in [false, true]) {
    testWidgets(
      'adding a person ${withInvite ? 'with' : 'without'} an invite uploads a picked photo after creation',
      (tester) async {
        final wire = PrivateAvatarWire();
        final locale = withInvite ? _en : _ru;
        final language = locale.languageCode;
        final clipboardWrites = _recordClipboard(tester);
        await _withField(tester, wire, locale, (field) async {
          if (!withInvite) {
            await _openAddPerson(tester, locale, name: 'Mira');
            await _tap(tester, addPersonAction(locale.languageCode));
            expect(
              personAddedHeading(locale.languageCode, 'Mira'),
              findsOneWidget,
            );
            await _tap(tester, skipPersonInvite(locale.languageCode));
            expect(wire.createdIds, hasLength(1));
            expect(wire.uploads, isEmpty);
            expect(wire.picks, 0);
            await field.notifyPersonChange(
              wire.createdIds.single,
              RealtimeOperation.insert,
            );
            expect(_node(wire.createdIds.single), findsOneWidget);
          }
          final sheet = await _openAddPerson(tester, locale, name: 'Sam');
          await _chooseDraftPhoto(tester, sheet, locale, _PhotoAction.add);
          expect(wire.picks, 1);
          expect(wire.uploads, isEmpty, reason: 'The person is still unsaved');
          final menu = await _openAvatarMenu(tester, sheet, locale);
          _expectPhotoControl(tester, menu, locale, _PhotoAction.change);
          expect(
            _in(menu, find.text(lookupL10n(locale).personCreateAvatarRemove)),
            findsOneWidget,
          );
          await _dismissAvatarMenu(tester);
          _expectPublicCopy(sheet);
          await _tap(tester, addPersonAction(language));
          expect(personAddedHeading(language, 'Sam'), findsOneWidget);
          expect(
            wire.calls.where((call) => call.field == 'phantomInviteEnsure'),
            isEmpty,
          );
          expect(clipboardWrites, isEmpty);
          if (withInvite) {
            await _tap(tester, copyPersonInvite(language));
          }

          final id = wire.createdIds.last;
          final create = wire.calls.lastWhere(
            (call) => call.field == 'phantomCreate',
          );
          expect(create.variables['name'], 'Sam');
          _expectUpload(wire, id);
          expect(
            wire.calls.indexOf(create),
            lessThan(wire.calls.indexOf(wire.uploads.single)),
          );
          if (withInvite) {
            final invite = wire.calls.singleWhere(
              (call) => call.field == 'phantomInviteEnsure',
            );
            expect(invite.variables['id'], id);
            expect(clipboardWrites.single, contains('/invite/$invitedCode'));
            await _tap(tester, finishPersonInvite(language));
          } else {
            expect(
              wire.calls.where((call) => call.field == 'phantomInviteEnsure'),
              isEmpty,
            );
            await _tap(tester, skipPersonInvite(language));
          }
          expect(personAddedHeading(language, 'Sam'), findsNothing);
          await field.notifyPersonChange(id, RealtimeOperation.insert);
          _expectPrivatePhoto(_node(id), wire, id);
        });
      },
      tags: const ['add-person-lifecycle'],
    );
  }

  testWidgets(
    'a newly loaded Field uses saved private photos and preserves public photos',
    (
      tester,
    ) async {
      final wire = PrivateAvatarWire(
        savedAvatars: [accountHolderId, accountlessId],
      );
      await _withField(tester, wire, _en, (field) async {
        final unchanged = _node(otherAccountHolderId);
        expect(
          _publicPhoto(unchanged, wire, otherAccountHolderId),
          findsOneWidget,
        );
        expect(wire.picks, 0);
        expect(wire.uploads, isEmpty);
        _expectMappedAccountlessFlag(wire, field.cubit, true);
        expect(
          [
            for (final id in [accountHolderId, accountlessId])
              _privatePhoto(_node(id), wire, id).evaluate().length,
          ],
          [1, 1],
          reason: 'Both photos are restored from the server on first load',
        );
        expect(
          _publicPhoto(_node(accountHolderId), wire, accountHolderId),
          findsNothing,
        );
        expect(
          _in(_node(accountlessId), find.text(accountlessEmoji)),
          findsNothing,
        );
        for (final id in [accountHolderId, accountlessId]) {
          _expectPrivateDownload(wire, id);
        }
        expect(
          wire.returnedAvatarFlags,
          contains(
            allOf(
              containsPair(accountHolderId, true),
              containsPair(otherAccountHolderId, false),
            ),
          ),
          reason:
              'The production query selects the saved-photo flag for both peers',
        );
      });
    },
  );

  testWidgets('the Field List shows the same private photos as the map', (
    tester,
  ) async {
    final wire = PrivateAvatarWire(
      savedAvatars: [accountHolderId, accountlessId],
    );
    await _withField(tester, wire, _en, (_) async {
      await _tap(tester, find.byIcon(Icons.view_list_outlined));
      final anna = find.byKey(
        const ValueKey('constellation.text.person_row.$accountHolderId'),
      );
      final amira = find.byKey(
        const ValueKey('constellation.text.phantom.$accountlessId'),
      );
      expect(_in(anna, find.text('Anna')), findsOneWidget);
      expect(_in(amira, find.text(accountlessName)), findsOneWidget);
      expect(
        [
          _privatePhoto(anna, wire, accountHolderId).evaluate().length,
          _privatePhoto(amira, wire, accountlessId).evaluate().length,
        ],
        [1, 1],
        reason: 'The rows for both people show their private photos',
      );
      expect(_publicPhoto(anna, wire, accountHolderId), findsNothing);
    });
  });

  for (final (id, name, description, rowKey) in const [
    (
      accountHolderId,
      'Anna',
      'a person with an account',
      'constellation.field_search.person.$accountHolderId',
    ),
    (
      accountlessId,
      accountlessName,
      'a person without an account',
      'constellation.field_search.phantom.$accountlessId',
    ),
  ]) {
    testWidgets('Field name search shows the private photo for $description', (
      tester,
    ) async {
      final wire = PrivateAvatarWire(savedAvatars: [id]);
      await _withField(tester, wire, _en, (_) async {
        await _tap(
          tester,
          find.byKey(const Key('constellation.app_bar.search')),
        );
        await tester.enterText(find.byType(TextField).last, name);
        await tester.pump(const Duration(milliseconds: 400));
        await _settle(tester);

        // Accountless name matches come from the loaded Field snapshot.
        final row = find.byKey(ValueKey(rowKey));
        expect(
          _in(row, find.text(name)),
          findsOneWidget,
          reason: 'The name search already shows a result for $name',
        );
        expect(
          _privatePhoto(row, wire, id),
          findsOneWidget,
          reason: 'The search result for $name shows their saved private photo',
        );
        expect(_publicPhoto(row, wire, id), findsNothing);
      });
    });
  }

  for (final emoji in [accountlessEmoji, null]) {
    testWidgets('Field search shows ${emoji ?? 'initials'} without a photo', (
      tester,
    ) async {
      await _withField(tester, PrivateAvatarWire(emoji: emoji), _ru, (_) async {
        await _tap(
          tester,
          find.byKey(const Key('constellation.app_bar.search')),
        );
        await tester.enterText(find.byType(TextField).last, accountlessName);
        await tester.pump(const Duration(milliseconds: 400));
        await _settle(tester);
        final row = find.byKey(
          const ValueKey('constellation.field_search.phantom.$accountlessId'),
        );
        expect(_in(row, find.text(emoji ?? 'AM')), findsOneWidget);
      });
    });
  }

  for (final (id, name, emoji, fallback) in const [
    (accountHolderId, 'Anna', null, 'public photo'),
    (accountlessId, accountlessName, accountlessEmoji, 'emoji'),
    (accountlessId, accountlessName, null, 'initials'),
  ]) {
    testWidgets(
      'removing a private photo restores the $fallback on the panel and map',
      (
        tester,
      ) async {
        final refresh = id == accountlessId ? _PostWriteFieldReply() : null;
        final wire = PrivateAvatarWire(
          savedAvatars: [id],
          emoji: emoji,
          responseFor: refresh?.respond,
        );
        await _withField(tester, wire, _ru, (_) async {
          final panel = await _openPanel(tester, id, name);
          _expectPrivatePhoto(panel, wire, id);
          _expectPublicCopy(panel);

          final controls = await _openPanelPhotoControls(tester, panel, id);
          _expectPhotoControl(tester, controls, _ru, _PhotoAction.change);
          final remove = _expectPhotoControl(
            tester,
            controls,
            _ru,
            _PhotoAction.remove,
          );
          await _tap(tester, remove);
          // If the panel asks for confirmation, use the dialog's remove action.
          final dialog = find.byType(AlertDialog);
          if (dialog.evaluate().isNotEmpty) {
            _expectPublicCopy(dialog);
            final l10n = lookupL10n(_ru);
            final ok = MaterialLocalizations.of(tester.element(dialog));
            final confirmation = _in(
              dialog,
              find.textContaining(
                RegExp(
                  [
                    _photoLabel(_ru, _PhotoAction.remove).pattern,
                    for (final label in [
                      l10n.buttonDelete,
                      l10n.buttonRemove,
                      ok.okButtonLabel,
                    ])
                      '^${RegExp.escape(label)}\$',
                  ].join('|'),
                  caseSensitive: false,
                ),
              ),
            );
            await _tap(tester, confirmation);
          }

          if (refresh != null) await refresh.finish(tester);
          final updatedControls = await _openPanelPhotoControls(
            tester,
            panel,
            id,
          );
          _expectPhotoControl(tester, updatedControls, _ru, _PhotoAction.add);
          expect(
            _photoControl(updatedControls, _ru, _PhotoAction.remove),
            findsNothing,
          );
          if (id == accountlessId) await _dismissAvatarMenu(tester);
          for (final surface in [panel, _node(id)]) {
            expect(_privatePhoto(surface, wire, id), findsNothing);
            if (id == accountHolderId) {
              expect(_publicPhoto(surface, wire, id), findsOneWidget);
            } else if (emoji != null) {
              expect(_in(surface, find.text(emoji)), findsOneWidget);
            } else {
              expect(_in(surface, find.text('AM')), findsOneWidget);
            }
          }
          _expectPublicCopy(panel);
        });
      },
    );
  }
}

// A settled popup animation does not mean the post-write Field read has
// finished. Hold that reply until the popup settles, then pump its updates.
class _PostWriteFieldReply {
  final _reply = Completer<void>();
  var _afterWrite = false;
  var _requested = false;

  Future<Object?> respond(AvatarWireCall call) async {
    switch (call.field) {
      case 'personPrivateAvatarUpload':
      case 'personPrivateAvatarDelete':
        _afterWrite = true;
      case 'constellationField' when _afterWrite && !_requested:
        _requested = true;
        await _reply.future;
    }
    return null; // Use the ordinary wire payload.
  }

  Future<void> finish(WidgetTester tester) async {
    _reply.complete();
    expect(_requested, isTrue, reason: 'The photo write refreshed the Field');
    await _settle(tester);
  }
}

Finder _node(String id) => find.byKey(
  TestIds.key(TestIds.graphNode(id.startsWith('PH') ? 'fh:$id' : id)),
);

Finder _in(Finder scope, Finder match) =>
    find.descendant(of: scope, matching: match);

Future<Finder> _openPanel(WidgetTester tester, String id, String name) async {
  await _tap(tester, _node(id));
  final panel = id == accountHolderId
      ? find.byType(GraphPersonContextPanel)
      : find.byType(PhantomContextPanel);
  expect(panel, findsOneWidget);
  expect(_in(panel, find.text(name)), findsOneWidget);
  _expectPublicCopy(panel);
  return panel;
}

Future<Finder> _openAddPerson(
  WidgetTester tester,
  Locale locale, {
  required String name,
}) async {
  final l10n = lookupL10n(locale);
  await _tap(
    tester,
    find.byKey(const Key('constellation.app_bar.create_here')),
  );
  await _tap(tester, find.text(l10n.personCreateAction));
  final sheet = find
      .ancestor(
        of: find.text(l10n.personCreateTitle),
        matching: find.byType(SingleChildScrollView),
      )
      .first;
  final editor = _in(sheet, find.byType(EditableText)).first;
  expect(editor, findsOneWidget);
  await tester.enterText(editor, name);
  await tester.pump();
  _expectPublicCopy(sheet);
  return sheet;
}

Finder _avatarMenu(Finder surface, Locale locale) => _in(
  surface,
  find.byWidgetPredicate(
    (widget) =>
        widget is PopupMenuButton<dynamic> &&
        widget.tooltip == lookupL10n(locale).personCreateAvatar,
  ),
);

Future<Finder> _openPanelPhotoControls(
  WidgetTester tester,
  Finder panel,
  String id,
) async {
  if (id == accountlessId) return _openAvatarMenu(tester, panel, _ru);
  return panel;
}

Future<Finder> _openAvatarMenu(
  WidgetTester tester,
  Finder surface,
  Locale locale,
) async {
  await _tap(tester, _avatarMenu(surface, locale));
  return find.byWidgetPredicate((widget) => widget is PopupMenuItem<dynamic>);
}

Future<void> _dismissAvatarMenu(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await _settle(tester);
}

Future<void> _chooseDraftPhoto(
  WidgetTester tester,
  Finder sheet,
  Locale locale,
  _PhotoAction action,
) async {
  final menu = await _openAvatarMenu(tester, sheet, locale);
  await _tap(tester, _expectPhotoControl(tester, menu, locale, action));
}

enum _PhotoAction { add, change, remove }

RegExp _photoLabel(Locale locale, _PhotoAction action) => RegExp(
  switch ((locale.languageCode, action)) {
    ('ru', _PhotoAction.add) => r'^(Добавить|Выбрать|Загрузить) фото(графию)?$',
    ('ru', _PhotoAction.change) =>
      r'^(Изменить|Сменить|Заменить) фото(графию)?$',
    ('ru', _PhotoAction.remove) => r'^Удалить фото(графию)?$',
    (_, _PhotoAction.add) => r'^(Add|Choose|Pick|Upload)( a)? photo$',
    (_, _PhotoAction.change) => r'^(Change|Replace) photo$',
    (_, _PhotoAction.remove) => r'^(Remove|Delete) photo$',
  },
  caseSensitive: false,
);

Finder _photoControl(Finder scope, Locale locale, _PhotoAction action) {
  final pattern = _photoLabel(locale, action);
  final text = _in(scope, find.textContaining(pattern, findRichText: true));
  if (text.evaluate().isNotEmpty) return text;
  return _in(scope, find.byTooltip(pattern));
}

Finder _expectPhotoControl(
  WidgetTester tester,
  Finder scope,
  Locale locale,
  _PhotoAction action,
) {
  final control = _photoControl(scope, locale, action);
  expect(
    control,
    findsOneWidget,
    reason:
        'The surface offers a visible ${action.name}-photo control in ${locale.languageCode}',
  );
  if (locale == _ru) {
    expect(
      _photoControl(scope, _en, action),
      findsNothing,
      reason: 'The photo control uses Russian throughout this surface',
    );
  }
  final widget = tester.widget(control);
  final copy = switch (widget) {
    Text() => widget.data ?? widget.textSpan!.toPlainText(),
    RichText() => widget.text.toPlainText(),
    Tooltip() => widget.message ?? widget.richMessage!.toPlainText(),
    RawTooltip(semanticsTooltip: final String label) => label,
    _ => throw StateError(
      'Unexpected photo label widget ${widget.runtimeType}',
    ),
  };
  _expectTranslatedPhotoLabel(copy, locale, action);
  return control;
}

void _expectTranslatedPhotoLabel(
  String copy,
  Locale locale,
  _PhotoAction action,
) {
  final en = _arb('en');
  final ru = _arb('ru');
  final active = locale == _ru ? ru : en;
  expect(
    active.keys.any((key) {
      final english = en[key];
      final russian = ru[key];
      return active[key] == copy &&
          english is String &&
          _photoLabel(_en, action).hasMatch(english) &&
          russian is String &&
          _photoLabel(_ru, action).hasMatch(russian);
    }),
    isTrue,
    reason: 'The displayed "$copy" label has a matching EN and RU ARB entry',
  );
}

Map<String, Object?> _arb(String language) =>
    jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
        as Map<String, Object?>;

void _expectPublicCopy(Finder scope) {
  final internal = RegExp(_privateWord, caseSensitive: false);
  expect(
    _in(scope, find.textContaining(internal, findRichText: true)),
    findsNothing,
  );
  expect(_in(scope, find.byTooltip(internal)), findsNothing);
}

ImageProvider? _imageProvider(Widget widget) => switch (widget) {
  Image() => widget.image,
  DecoratedBox(decoration: BoxDecoration(:final image)) => image?.image,
  _ => null,
};

ImageProvider? _withoutResize(ImageProvider? provider) =>
    provider is ResizeImage ? _withoutResize(provider.imageProvider) : provider;

Finder _image(Finder surface, bool Function(ImageProvider?) matches) => _in(
  surface,
  find.byWidgetPredicate(
    (widget) => matches(_withoutResize(_imageProvider(widget))),
    description: 'avatar image shown in the surface',
  ),
);

const _avatarSize = 31.5;
const _fallbackKey = ValueKey('unavailable-private-photo');

Finder _seededImage(Finder surface, PrivateAvatarWire wire) => _in(
  surface,
  find.byWidgetPredicate((widget) {
    final provider = widget is Image ? _withoutResize(widget.image) : null;
    return provider is MemoryImage &&
        listEquals(provider.bytes, wire.expectedPhotoBytes(accountHolderId));
  }, description: 'image backed by the downloaded JPEG'),
);

Iterable<Uri> _photoDownloads(PrivateAvatarWire wire) =>
    wire.downloads.where((url) => wire.isPrivateUrl(url, accountHolderId));

MaterialApp _avatarScreen(Widget child) => MaterialApp(
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  home: Scaffold(body: Center(child: child)),
);

Future<void> _mountAvatar(WidgetTester tester, PrivateAvatarWire wire) async {
  await tester.pumpWidget(
    _avatarScreen(
      PrivatePersonAvatar(
        objectKey: wire.objectKeyFor(accountHolderId),
        size: _avatarSize,
        fallback: const Text('Photo unavailable', key: _fallbackKey),
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _unmountAvatar(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  expect(find.byType(PrivatePersonAvatar), findsNothing);
}

Future<void> _withAvatar(
  WidgetTester tester,
  PrivateAvatarWire wire,
  Future<void> Function() body, {
  void Function(http.BaseRequest)? beforeRequest,
}) => wire.run((remote) async {
  GetIt.I.pushNewScope(
    init: (scope) => scope.registerSingleton<RemoteApiService>(remote),
  );
  try {
    await body();
  } finally {
    await _unmountAvatar(tester);
    await GetIt.I.popScope();
  }
}, beforeRequest: beforeRequest);

class _DelayedPhotoWire extends PrivateAvatarWire {
  _DelayedPhotoWire() : super(savedAvatars: [accountHolderId]);

  int attempts = 0;
  bool available = false;

  @override
  List<int>? imageAt(Uri uri) {
    if (isPrivateUrl(uri, accountHolderId)) {
      attempts++;
      if (!available) return null;
    }
    return super.imageAt(uri);
  }
}

Finder _publicPhoto(Finder surface, PrivateAvatarWire wire, String id) =>
    _image(
      surface,
      (provider) =>
          provider is UploadedImageProvider &&
          provider.uri == Uri.parse(wire.publicUrl(id)),
    );

Finder _privatePhoto(Finder surface, PrivateAvatarWire wire, String id) =>
    _image(
      surface,
      (provider) => switch (provider) {
        NetworkImage() => wire.isPrivateUrl(Uri.parse(provider.url), id),
        MemoryImage() => listEquals(
          provider.bytes,
          wire.expectedPhotoBytes(id),
        ),
        _ => false,
      },
    );

void _expectPrivateDownload(PrivateAvatarWire wire, String id) => expect(
  wire.downloads.any((url) => wire.isPrivateUrl(url, id)),
  isTrue,
  reason: 'The shown photo came from the owner-only download endpoint',
);

void _expectPrivatePhoto(Finder surface, PrivateAvatarWire wire, String id) {
  expect(_privatePhoto(surface, wire, id), findsOneWidget);
  _expectPrivateDownload(wire, id);
}

void _expectUpload(PrivateAvatarWire wire, String id) {
  expect(wire.picks, 1);
  expect(wire.uploads, hasLength(1));
  final upload = wire.uploads.single;
  expect(upload.isMutation, isTrue);
  expect(upload.path, '/api/v2/graphql');
  final isAccountless = id.startsWith('PH');
  expect(upload.variables['subjectUserId'], isAccountless ? isNull : id);
  expect(upload.variables['subjectPhantomId'], isAccountless ? id : isNull);
  expect(upload.file, orderedEquals(wire.pickedBytes));
}

void _expectMappedAccountlessFlag(
  PrivateAvatarWire wire,
  ConstellationCubit cubit,
  bool expected,
) {
  final flags = wire.returnedAvatarFlags
      .map((response) => response[accountlessId])
      .nonNulls;
  expect(flags, isNotEmpty, reason: 'The Field query requests the photo flag');
  expect(flags.last, expected);
  final selected = cubit.state.field!.phantoms.singleWhere(
    (entry) => entry.id == accountlessId,
  );
  expect(
    selected.hasPrivateAvatar,
    expected,
    reason:
        'The real Field repository maps the transport flag into cubit state',
  );
}

Future<void> _press(WidgetTester tester, Finder finder) async {
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.pump();
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await _press(tester, finder);
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 50),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 4),
  );
  expect(tester.takeException(), isNull);
}

List<String> _recordClipboard(WidgetTester tester) {
  final writes = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final data = call.arguments as Map<Object?, Object?>;
        writes.add(data['text']! as String);
      }
      return null;
    });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return writes;
}

typedef _MountedField = ({
  ConstellationCubit cubit,
  Future<void> Function(String, RealtimeOperation) notifyPersonChange,
});

Future<void> _withField(
  WidgetTester tester,
  PrivateAvatarWire wire,
  Locale locale,
  Future<void> Function(_MountedField) scenario,
) => wire.run((remote) async {
  final realtime = buildTestRealtimeSync();
  final clock = FakeClockPort(avatarFixtureTime);
  final wakeUp = FakeWakeUpPort();
  addTearDown(realtime.port.dispose);
  final fixture = ConstellationStoreFixture(
    ConstellationRepository(remote),
    accountId: avatarViewer.id,
    clock: clock,
    wakeUp: wakeUp,
    realtime: realtime.case_,
  );
  final search = ConstellationFieldSearchCase(
    ConstellationFieldSearchRepository(remote),
  );
  final cubit = ConstellationCubit(
    case_: fixture.store,
    viewer: avatarViewer,
    loadOnCreate: false,
    fieldSearchCase: search,
  );
  addTearDown(cubit.close);

  final getIt = GetIt.I
    ..pushNewScope(
      init: (scope) {
        final images = ImageRepository();
        scope
          ..registerSingleton<RemoteApiService>(remote)
          ..registerSingleton<RemoteRequestClient>(remote)
          ..registerSingleton<Logger>(Logger('private-avatar-field-test'))
          ..registerSingleton<ImageRepository>(images)
          ..registerSingleton<BeaconImagePort>(images)
          ..registerSingleton<ConstellationFieldStoreCase>(fixture.store)
          ..registerSingleton<ConstellationFieldSearchCase>(search)
          ..registerSingleton<PersonNoteRepositoryPort>(
            PersonNoteRepository(remote),
          )
          ..registerSingleton<PhantomRepositoryPort>(PhantomRepository(remote));
      },
    );
  addTearDown(getIt.popScope);

  final composer = buildComposerHarnessComposer(eligible: const {});
  if (locale == _ru) await usePhoneSurface(tester);
  await cubit.load().timeout(const Duration(seconds: 4));
  expect(cubit.state.loadError, isNull);
  expect(wire.calls.any((call) => call.field == 'constellationField'), isTrue);
  await pumpConstellationBody(
    tester,
    cubit,
    size: locale == _ru ? kPhoneSurface : const Size(1200, 900),
    locale: locale,
    disableAnimations: true,
    wrapBody: (body) => BlocProvider<ConstellationComposerCubit>.value(
      value: composer,
      child: ConstellationFieldSearchLayout(
        child: Scaffold(
          body: Column(
            children: [
              ConstellationAppBarRow(
                legendExpanded: false,
                onToggleLegend: () {},
              ),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    ),
  );
  try {
    await _settle(tester);
    expect(_node(wire.replayedAvatar?.id ?? accountHolderId), findsOneWidget);
    expect(_node(accountlessId), findsOneWidget);
    await scenario((
      cubit: cubit,
      notifyPersonChange: (id, operation) async {
        realtime.port.emitChange(
          RealtimeEntityChange(
            kind: RealtimeEntityKind.phantom,
            aggregateId: id,
            operation: operation,
            source: RealtimeChangeSource.serverInvalidation,
          ),
        );
        await tester.pump();
        const refreshWindow = Duration(seconds: 3);
        clock.advance(refreshWindow);
        wakeUp.elapse(refreshWindow);
        await _settle(tester);
      },
    ));
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }
});
