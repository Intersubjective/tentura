@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:image/image.dart' as img;
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';
import 'package:tentura/features/phantoms/ui/widget/private_avatar_actions.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import 'fixtures/private_avatar_wire.dart';
import 'fixtures/rejected_private_photo.dart';

const _en = Locale('en');
const _ru = Locale('ru');
const _maxAvatarPixels = 1048576;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('uploads the original JPEG at the avatar pixel limit', (
    tester,
  ) async {
    final bytes = img.encodeJpg(
      img.Image(width: 1024, height: kMaxPrivateAvatarPixels ~/ 1024),
    );
    final wire = PrivateAvatarWire(
      pickedImage: (bytes: bytes, name: 'portrait.jpg'),
    );
    await _pickAvatar(tester, wire, _en, () async {
      expect(wire.uploads.single.file, bytes);
    });
  });

  testWidgets('uploads GIFs as JPEG within the avatar pixel limit', (
    tester,
  ) async {
    Future<img.Image> uploadGif(int width, int height) async {
      final wire = PrivateAvatarWire(
        // The gallery returns the original bytes, as it does for GIFs on web.
        pickedImage: (
          bytes: img.encodeGif(img.Image(width: width, height: height)),
          name: 'portrait.gif',
        ),
      );
      await _pickAvatar(tester, wire, _en, () async {
        expect(find.byType(SnackBar), findsNothing);
      });
      final bytes = Uint8List.fromList(wire.uploads.single.file!);
      final jpeg = img.decodeJpg(bytes);
      expect(
        jpeg,
        isNotNull,
        reason: 'the upload must contain a decodable JPEG',
      );
      return jpeg!;
    }

    final withinLimit = await uploadGif(800, 600);
    expect((withinLimit.width, withinLimit.height), (800, 600));

    final oversized = await uploadGif(2000, 1500);
    expect(oversized.width, closeTo(oversized.height * 4 / 3, 1));
    expect(
      oversized.width * oversized.height,
      lessThanOrEqualTo(_maxAvatarPixels),
    );
  });

  testWidgets(
    'explains a private photo format rejection consistently in Russian and English',
    (tester) async {
      await usePhoneSurface(tester);
      final translations = <String, String>{};
      final selectedFiles = <String, List<List<String>>>{};
      for (final locale in [_ru, _en]) {
        final l10n = lookupL10n(locale);
        final wire = _rejectedUpload('Invalid JPEG image');
        await _pickAvatar(tester, wire, locale, () async {
          expect(tester.takeException(), isNull);
          final messages = privatePhotoSnackMessages(tester, l10n);
          expect(messages, hasLength(1));
          translations[locale.languageCode] = messages.single;
        }, hasPhoto: true);
        selectedFiles[locale.languageCode] = [];
        for (final rejected in [
          RejectedPrivatePhoto.textWithJpegExtension,
          RejectedPrivatePhoto.corruptJpeg,
        ]) {
          await _withPhotoActions(
            tester,
            PrivateAvatarWire(
              pickedImage: rejected.pick,
              uploadError: wireRejectsInvalidJpeg(rejected),
            ),
            locale,
            true,
            (_) async {
              await tester.tap(find.byTooltip(l10n.personPhotoChange));
              await pumpPrivatePhotoFeedback(tester);
              selectedFiles[locale.languageCode]!.add(
                privatePhotoSnackMessages(tester, l10n),
              );
            },
          );
        }
      }
      expect(translations, translatedPrivatePhotoError(size: false));
      for (final language in translations.keys) {
        expect(
          selectedFiles[language],
          [
            [translations[language]],
            [translations[language]],
          ],
        );
      }
    },
  );

  group('Rejecting a private photo pick', () {
    for (final rejected in RejectedPrivatePhoto.values) {
      testWidgets(
        '${rejected.description} shows a translated error and allows a new photo',
        (tester) async {
          await usePhoneSurface(tester);
          final outcomes = <String, Object>{};
          final translations = <String, String>{};
          for (final locale in [_ru, _en]) {
            final wire = PrivateAvatarWire(
              savedAvatars: [accountHolderId],
              pickedImage: rejected.pick,
              uploadErrorFor: (call) =>
                  listEquals(call.file, rejected.pick.bytes)
                  ? wireRejectsInvalidJpeg(rejected)
                  : null,
            );
            final l10n = lookupL10n(locale);
            await _withPhotoActions(tester, wire, locale, true, (
              changes,
            ) async {
              final change = find.byTooltip(l10n.personPhotoChange);
              IconButton buttonFor(String tooltip) => tester.widget<IconButton>(
                find.byWidgetPredicate(
                  (widget) => widget is IconButton && widget.tooltip == tooltip,
                ),
              );
              await tester.tap(change);
              await pumpPrivatePhotoFeedback(tester);

              final messages = privatePhotoSnackMessages(tester, l10n);
              if (messages.length == 1) {
                translations[locale.languageCode] = messages.single;
              }
              final rejectedUploads = wire.uploads.length;
              final rejectedChanges = changes();
              expect(tester.takeException(), isNull);
              expect(wire.picks, 1);
              expect(buttonFor(l10n.personPhotoChange).onPressed, isNotNull);
              expect(buttonFor(l10n.personPhotoRemove).onPressed, isNotNull);

              wire.chooseNextPhoto(validPrivatePhoto);
              await tester.tap(change);
              await pumpPrivatePhotoFeedback(tester);
              expect(wire.picks, 2);
              final retry = wire.uploads.skip(rejectedUploads).single;
              expect(retry.variables['subjectUserId'], accountHolderId);
              expect(isValidPrivatePhotoUpload(retry.file), isTrue);
              expect(changes() - rejectedChanges, 1);
              outcomes[locale.languageCode] = {
                'snack messages': messages,
                'uploads for the rejected file': rejectedUploads,
                'callbacks for the rejected file': rejectedChanges,
              };
            });
          }
          expect(
            outcomes,
            {
              for (final locale in [_ru, _en])
                locale.languageCode: {
                  'snack messages': [
                    localizedPrivatePhotoError(
                      locale,
                      size: rejected.isSizeError,
                    ),
                  ],
                  'uploads for the rejected file': 0,
                  'callbacks for the rejected file': 0,
                },
            },
          );
          expect(
            translations,
            translatedPrivatePhotoError(size: rejected.isSizeError),
          );
        },
        timeout: const Timeout(Duration(seconds: 90)),
      );
    }

    testWidgets(
      'Remove still deletes a saved private photo after a format error',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        const rejected = RejectedPrivatePhoto.textWithJpegExtension;
        final wire = PrivateAvatarWire(
          savedAvatars: [accountHolderId],
          pickedImage: rejected.pick,
          uploadError: wireRejectsInvalidJpeg(rejected),
        );
        final l10n = lookupL10n(_ru);
        await _withPhotoActions(tester, wire, _ru, true, (changes) async {
          await tester.tap(find.byTooltip(l10n.personPhotoChange));
          await pumpPrivatePhotoFeedback(tester);
          final messages = privatePhotoSnackMessages(tester, l10n);
          expect(changes(), 0);
          await tester.tap(find.byTooltip(l10n.personPhotoRemove));
          await pumpPrivatePhotoFeedback(tester);
          final deletes = wire.calls.where(
            (call) => call.field == 'personPrivateAvatarDelete',
          );
          expect(deletes.single.variables['subjectUserId'], accountHolderId);
          expect(changes(), 1);
          expect(tester.takeException(), isNull);
          expect(messages, [localizedPrivatePhotoError(_ru, size: false)]);
        });
      },
    );
  });

  testWidgets('explains an avatar dimension rejection in English and Russian', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final messages = <Locale, String>{};
    for (final locale in [_en, _ru]) {
      final l10n = lookupL10n(locale);
      await _pickAvatar(
        tester,
        _rejectedUpload('JPEG dimensions are too large'),
        locale,
        () async {
          final snackbar = find.byType(SnackBar);
          expect(snackbar, findsOneWidget);
          expect(tester.takeException(), isNull);
          final content = tester.widget<SnackBar>(snackbar).content;
          final text = tester
              .widgetList<RichText>(
                find.descendant(
                  of: find.byWidget(content),
                  matching: find.byType(RichText),
                  matchRoot: true,
                ),
              )
              .map((widget) => widget.text.toPlainText())
              .toSet();
          messages[locale] = text.singleWhere(
            (label) => label != l10n.copyErrorDetails,
          );
        },
      );
    }

    final english = messages[_en]!;
    final russian = messages[_ru]!;
    expect(
      messages,
      allOf(
        containsPair(_en, isNot(lookupL10n(_en).errorGenericAction)),
        containsPair(_ru, isNot(lookupL10n(_ru).errorGenericAction)),
      ),
    );
    expect(
      english.toLowerCase(),
      contains(RegExp('large|big|smaller|dimension|pixel|resolution')),
    );
    expect(
      russian.toLowerCase(),
      contains(RegExp('больш|размер|пиксел|разрешен')),
    );
    expect(russian, isNot(english));

    final enCatalog = _catalog('en');
    final ruCatalog = _catalog('ru');
    expect(
      enCatalog.entries.where(
        (entry) => entry.value == english && ruCatalog[entry.key] == russian,
      ),
      isNotEmpty,
      reason: 'both rendered messages must come from the same localized entry',
    );
  });
}

Map<String, Object?> _catalog(String language) =>
    jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
        as Map<String, Object?>;

PrivateAvatarWire _rejectedUpload(String message) => PrivateAvatarWire(
  uploadError: {
    'message': message,
    'extensions': {'code': '1001', 'path': ''},
  },
);

Future<void> _pickAvatar(
  WidgetTester tester,
  PrivateAvatarWire wire,
  Locale locale,
  Future<void> Function() verify, {
  bool hasPhoto = false,
}) => _withPhotoActions(tester, wire, locale, hasPhoto, (changes) async {
  final l10n = lookupL10n(locale);
  await tester.tap(
    find.byTooltip(hasPhoto ? l10n.personPhotoChange : l10n.personPhotoAdd),
  );
  await tester.pumpAndSettle();

  expect(wire.picks, 1);
  expect(wire.uploads, hasLength(1));
  expect(wire.uploads.single.variables['subjectUserId'], accountHolderId);
  expect(changes(), wire.uploadError == null ? 1 : 0);
  await verify();
});

Future<void> _withPhotoActions(
  WidgetTester tester,
  PrivateAvatarWire wire,
  Locale locale,
  bool hasPhoto,
  Future<void> Function(int Function()) scenario,
) => wire.run((remote) async {
  final getIt = GetIt.I
    ..pushNewScope(
      init: (scope) => scope
        ..registerSingleton<RemoteApiService>(remote)
        ..registerSingleton<ImageRepository>(ImageRepository())
        ..registerSingleton<Logger>(Logger('private-avatar-upload-test')),
    );
  var changes = 0;
  try {
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: PrivateAvatarActions(
            subject: const UserNoteSubject(accountHolderId),
            hasPhoto: hasPhoto,
            onChanged: () async => changes++,
          ),
        ),
      ),
    );
    await scenario(() => changes);
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await getIt.popScope();
  }
});
