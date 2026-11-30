@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:image/image.dart' as img;
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';
import 'package:tentura/features/phantoms/ui/widget/private_avatar_actions.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import 'fixtures/private_avatar_wire.dart';

const _en = Locale('en');
const _ru = Locale('ru');
const _maxAvatarPixels = 1048576;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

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

  testWidgets('explains an avatar dimension rejection in English and Russian', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final messages = <Locale, String>{};
    for (final locale in [_en, _ru]) {
      final l10n = lookupL10n(locale);
      await _pickAvatar(
        tester,
        _rejectedUpload('Invalid JPEG image'),
        locale,
        () async {
          expect(
            find.descendant(
              of: find.byType(SnackBar),
              matching: find.text(l10n.errorGenericAction, findRichText: true),
            ),
            findsOneWidget,
          );
        },
      );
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
  Future<void> Function() verify,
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
            hasPhoto: false,
            onChanged: () async => changes++,
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip(lookupL10n(locale).personPhotoAdd));
    await tester.pumpAndSettle();

    expect(wire.picks, 1);
    expect(wire.uploads, hasLength(1));
    expect(wire.uploads.single.variables['subjectUserId'], accountHolderId);
    expect(changes, wire.uploadError == null ? 1 : 0);
    await verify();
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await getIt.popScope();
  }
});
