// The «My facts» screen of the own profile: the viewer's saved facts, opened
// from the profile and driven over the stubbed wire.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/components/server_image_provider.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_picker_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../../support/my_facts_app_harness.dart';
import '../../support/shared_row_widget.dart';

const _phone = Size(375, 667);
const _desktop = Size(1440, 900);
const _ru = Locale('ru');
const _en = Locale('en');

const _requestId = 'Brequest00001';
const _postId = 'Bpost00000001';

const _f1 = 'Ffact00000001';
const _f2 = 'Ffact00000002';
const _f3 = 'Ffact00000003';
const _f4 = 'Ffact00000004';
const _gone = 'Fgone00000001';

// Server order is newest first; alphabetical order would be the reverse.
const _newText = 'Wi-Fi password is on the fridge';
const _oldText = 'Gate code 4471';
const _photoText = 'Parking permit';
const _unsavedText = 'Alarm code 9090';
const _longText =
    'Spare key: under the third flower pot by the blue door.\n'
    'Turn it twice to the left, then push.\n'
    'Leave it where you found it, and tell the neighbour on the second floor '
    'that you were there.';

const _removeEn = 'Remove from my facts';
const _removeRu = 'Убрать из моих фактов';
const _unavailableEn = 'No longer available';
const _unavailableRu = 'Больше недоступен';

String _remove(Locale l) => l == _ru ? _removeRu : _removeEn;

String _unavailable(Locale l) => l == _ru ? _unavailableRu : _unavailableEn;

List<Map<String, Object?>> _twoFacts() => [
  savedRow(_f2, _newText, beaconId: _postId, beaconKind: 1),
  savedRow(_f1, _oldText),
];

final Finder _menuItems = find.byWidgetPredicate((w) => w is PopupMenuItem);

Future<void> _openMenu(WidgetTester tester, String rowText) async {
  final more = inFactRow(rowText, find.byIcon(Icons.more_vert));
  expect(more, findsOneWidget, reason: 'the row has a ⋮ menu');
  await tester.tap(more);
  await tester.pumpAndSettle();
}

int _listRequests(SavedFactsWire wire) =>
    wire.sent.where((n) => n == 'BeaconFactCardSavedList').length;

/// Removes the unavailable row, whose only action is removal: either a
/// remove button or a ⋮ menu with that single item.
Future<void> _removeUnavailable(WidgetTester tester, Locale locale) async {
  final text = _unavailable(locale);
  final l10n = lookupL10n(locale);
  if (inFactRow(text, find.byIcon(Icons.more_vert)).evaluate().isNotEmpty) {
    await _openMenu(tester, text);
    expect(_menuItems, findsOneWidget);
    expect(find.text(l10n.beaconRoomFactCardActionCopy), findsNothing);
    await tester.tap(find.text(_remove(locale)));
  } else {
    expect(inFactRow(text, find.byType(IconButton)), findsOneWidget);
    expect(
      inFactRow(text, find.byWidgetPredicate((w) => w is PopupMenuButton)),
      findsNothing,
    );
    expect(find.text(l10n.beaconRoomFactCardActionCopy), findsNothing);
    final button = inFactRow(text, find.byTooltip(_remove(locale)));
    expect(button, findsOneWidget);
    await tester.tap(button);
  }
  await pumpRealAsync(tester);
}

void main() {
  setUpAll(initializeDateFormatting);

  group('the saved list', () {
    for (final (size, locale) in [(_phone, _ru), (_desktop, _en)]) {
      testWidgets(
        'shows every saved fact newest first, with its photo or its text, at '
        '${size.width.toInt()}×${size.height.toInt()}',
        (tester) async {
          const author = 'Uphoto000001';
          final wire = await SavedFactsWire.start(
            tester,
            rows: [
              savedRow(_f2, _newText, beaconId: _postId, beaconKind: 1),
              savedRow(_f1, _oldText),
              savedRow(
                _f3,
                '',
                attachmentsJson: photoAttachments(
                  author: author,
                  firstPhoto: 'Ifirst000001',
                  secondPhoto: 'Isecond00001',
                ),
              ),
              savedRow(
                _f4,
                _photoText,
                attachmentsJson: photoAttachments(
                  author: author,
                  firstPhoto: 'Ithird000001',
                  secondPhoto: 'Ifourth00001',
                ),
              ),
            ],
          );
          await pumpOwnProfileApp(
            tester,
            wire: wire,
            size: size,
            locale: locale,
          );
          await openMyFacts(tester, locale: locale);

          expect(wire.sent, contains('BeaconFactCardSavedList'));
          expect(wire.sent, isNot(contains('BeaconFactCardSearch')));
          final fallback = lookupL10n(
            locale,
          ).beaconRoomPinFactAttachmentBodyFallback;
          expect(find.text(_newText), findsOneWidget);
          expect(find.text(_oldText), findsOneWidget);
          expect(find.text(fallback), findsOneWidget);
          final ys = [
            for (final t in [_newText, _oldText, fallback, _photoText])
              tester.getTopLeft(find.text(t)).dy,
          ];
          expect(ys, orderedEquals([...ys]..sort()), reason: 'server order');

          for (final (rowText, photo) in [
            (fallback, 'Ifirst000001'),
            (_photoText, 'Ithird000001'),
          ]) {
            final image = inFactRow(rowText, find.byType(Image));
            expect(image, findsOneWidget);
            expect(
              tester.widget<Image>(image).image,
              isA<UploadedImageProvider>().having(
                (p) => p.uri,
                'first photo',
                Uri.parse(serverImageUrl(authorId: author, imageId: photo)),
              ),
            );
          }
          expect(inFactRow(_oldText, find.byType(Image)), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'leaves out a fact the app has read but the viewer has not saved',
      (tester) async {
        final wire = await SavedFactsWire.start(
          tester,
          rows: _twoFacts(),
          unsavedFactText: _unsavedText,
        );
        await pumpOwnProfileApp(tester, wire: wire, size: _phone);
        final hits = await tester.runAsync(
          () => wire.repository.search(query: 'code'),
        );
        expect(hits!.single.factText, _unsavedText);

        await openMyFacts(tester);

        expect(find.text(_newText), findsOneWidget);
        expect(find.text(_oldText), findsOneWidget);
        expect(find.text(_unsavedText), findsNothing);
      },
    );

    testWidgets(
      'uses the same row widget as the fact picker',
      (tester) async {
        final wire = await SavedFactsWire.start(tester, rows: _twoFacts());
        await pumpOwnProfileApp(tester, wire: wire, size: _phone);
        await openMyFacts(tester);
        final screenRow = rowWidgetOf(tester, find.text(_oldText));

        final context = tester.element(find.text(_oldText));
        unawaited(
          showFactPickFromAvailableSheet(
            context,
            beaconId: 'Bother0000001',
            isPost: false,
            onBrought: () async {},
          ),
        );
        await pumpRealAsync(tester);
        final pickerRow = rowWidgetOf(
          tester,
          find.descendant(
            of: find.byType(FactPickerSheet),
            matching: find.text(_oldText),
          ),
        );

        expect(
          screenRow,
          pickerRow,
          reason: 'one row widget serves both lists',
        );
      },
    );
  });

  group('opening a fact', () {
    for (final (name, text, path, factId) in [
      ('Request', _oldText, '$kPathBeaconView/$_requestId', _f1),
      ('Post', _newText, '$kPathPostView/$_postId', _f2),
    ]) {
      testWidgets(
        'a tap opens the $name where the fact lives, with the fact in focus, '
        'and copies nothing',
        (tester) async {
          final wire = await SavedFactsWire.start(tester, rows: _twoFacts());
          final router = await pumpOwnProfileApp(
            tester,
            wire: wire,
            size: _phone,
          );
          await openMyFacts(tester);

          await tester.tap(find.text(text));
          await pumpRealAsync(tester);

          final location = routerLocation(router);
          expect(location.path, path);
          expect(location.queryParameters[kQueryFocusFact], factId);
          expect(wire.sent, isNot(contains('BeaconFactCardCopy')));
        },
      );
    }
  });

  group('copying a fact', () {
    for (final (locale, confirmation) in [
      (_en, 'Copied to clipboard.'),
      (_ru, 'Скопировано в буфер обмена.'),
    ]) {
      testWidgets(
        'the ⋮ menu puts the whole text on the clipboard and says '
        '«$confirmation»',
        (tester) async {
          final copied = recordClipboard(tester);
          final wire = await SavedFactsWire.start(
            tester,
            rows: [savedRow(_f1, _longText)],
          );
          await pumpOwnProfileApp(
            tester,
            wire: wire,
            size: _phone,
            locale: locale,
          );
          await openMyFacts(tester, locale: locale);

          await _openMenu(tester, _longText);
          expect(_menuItems, findsNWidgets(2), reason: 'copy and remove only');
          expect(find.text(_remove(locale)), findsOneWidget);
          await tester.tap(
            find.text(lookupL10n(locale).beaconRoomFactCardActionCopy),
          );
          await pumpRealAsync(tester);

          expect(copied, [_longText]);
          expect(
            find.text(confirmation, findRichText: true),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('removing a fact', () {
    for (final locale in [_en, _ru]) {
      testWidgets(
        '«${_remove(locale)}» unsaves that fact only, and removing the last '
        'one shows the empty state',
        (tester) async {
          final wire = await SavedFactsWire.start(tester, rows: _twoFacts());
          await pumpOwnProfileApp(
            tester,
            wire: wire,
            size: _phone,
            locale: locale,
          );
          await openMyFacts(tester, locale: locale);
          final listRequests = _listRequests(wire);

          await _openMenu(tester, _newText);
          await tester.tap(find.text(_remove(locale)));
          await pumpRealAsync(tester);

          expect(wire.unsaveVariables, [
            {'factCardId': _f2},
          ]);
          expect(find.text(_newText), findsNothing);
          expect(find.text(_oldText), findsOneWidget);
          expect(_listRequests(wire), listRequests, reason: 'no reload');

          await _openMenu(tester, _oldText);
          await tester.tap(find.text(_remove(locale)));
          await pumpRealAsync(tester);

          expect(wire.unsaveVariables.last, {'factCardId': _f1});
          expect(find.text(_oldText), findsNothing);
          expect(_listRequests(wire), listRequests, reason: 'no reload');
          expect(
            find.textContaining(
              lookupL10n(locale).beaconRoomFactCardActionSave,
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final locale in [_en, _ru]) {
      testWidgets(
        'a failed removal keeps the row and reports the error '
        '(${locale.languageCode})',
        (tester) async {
          final wire = await SavedFactsWire.start(
            tester,
            rows: _twoFacts(),
            failUnsave: true,
          );
          await pumpOwnProfileApp(
            tester,
            wire: wire,
            size: _phone,
            locale: locale,
          );
          await openMyFacts(tester, locale: locale);

          await _openMenu(tester, _newText);
          await tester.tap(find.text(_remove(locale)));
          await pumpRealAsync(tester);

          expect(wire.unsaveVariables, hasLength(1));
          expect(find.text(_newText), findsOneWidget);
          expect(find.text(_oldText), findsOneWidget);
          expect(
            find.text(
              lookupL10n(locale).errorGenericAction,
              findRichText: true,
            ),
            findsOneWidget,
          );
        },
      );
    }
  });

  group('origin', () {
    for (final (locale, fromRequest, fromPost) in [
      (_en, 'From a Request', 'From a Post'),
      (_ru, 'Из запроса', 'Из поста'),
    ]) {
      testWidgets(
        'each available row says «$fromRequest» or «$fromPost»; an '
        'unavailable row says neither',
        (tester) async {
          final wire = await SavedFactsWire.start(
            tester,
            rows: [..._twoFacts(), unavailableRow(_gone)],
          );
          await pumpOwnProfileApp(
            tester,
            wire: wire,
            size: _phone,
            locale: locale,
          );
          await openMyFacts(tester, locale: locale);

          expect(inFactRow(_oldText, find.text(fromRequest)), findsOneWidget);
          expect(inFactRow(_oldText, find.text(fromPost)), findsNothing);
          expect(inFactRow(_newText, find.text(fromPost)), findsOneWidget);
          expect(inFactRow(_newText, find.text(fromRequest)), findsNothing);
          final gone = _unavailable(locale);
          expect(inFactRow(gone, find.text(fromRequest)), findsNothing);
          expect(inFactRow(gone, find.text(fromPost)), findsNothing);
          expect(find.text(fromRequest), findsOneWidget);
          expect(find.text(fromPost), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('a fact the viewer can no longer access', () {
    for (final locale in [_en, _ru]) {
      testWidgets(
        'stays in place as «${_unavailable(locale)}», opens nothing and can '
        'only be removed',
        (tester) async {
          final wire = await SavedFactsWire.start(
            tester,
            rows: [
              savedRow(_f2, _newText),
              unavailableRow(_gone),
              savedRow(_f1, _oldText),
            ],
          );
          final router = await pumpOwnProfileApp(
            tester,
            wire: wire,
            size: _phone,
            locale: locale,
          );
          await openMyFacts(tester, locale: locale);
          final gone = _unavailable(locale);

          expect(find.text(gone), findsOneWidget);
          final y = tester.getTopLeft(find.text(gone)).dy;
          expect(y, greaterThan(tester.getTopLeft(find.text(_newText)).dy));
          expect(y, lessThan(tester.getTopLeft(find.text(_oldText)).dy));
          expect(inFactRow(gone, find.byType(Image)), findsNothing);

          final before = routerLocation(router);
          final sentBefore = wire.sent.length;
          await tester.tap(find.text(gone));
          await pumpRealAsync(tester);
          expect(routerLocation(router), before);
          expect(wire.sent, hasLength(sentBefore));
          expect(find.text(gone), findsOneWidget);

          final listRequests = _listRequests(wire);
          await _removeUnavailable(tester, locale);
          expect(_listRequests(wire), listRequests, reason: 'no reload');

          expect(wire.unsaveVariables, [
            {'factCardId': _gone},
          ]);
          expect(find.text(gone), findsNothing);
          expect(find.text(_newText), findsOneWidget);
          expect(find.text(_oldText), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('nothing to show', () {
    for (final (size, locale) in [(_phone, _ru), (_desktop, _en)]) {
      // The label of the fact menu's own save action.
      final action = lookupL10n(locale).beaconRoomFactCardActionSave;
      testWidgets('an empty list explains how to save, naming «$action»', (
        tester,
      ) async {
        expect(
          action,
          locale == _ru ? 'Сохранить в мои факты' : 'Save to my facts',
        );
        final wire = await SavedFactsWire.start(tester);
        await pumpOwnProfileApp(
          tester,
          wire: wire,
          size: size,
          locale: locale,
        );
        await openMyFacts(tester, locale: locale);

        expect(wire.sent, contains('BeaconFactCardSavedList'));
        expect(find.textContaining(action), findsOneWidget);
        expect(
          find.text(lookupL10n(locale).errorGenericAction),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      });
    }

    for (final locale in [_en, _ru]) {
      testWidgets(
        'a list that fails to load shows the error, not the empty text '
        '(${locale.languageCode})',
        (tester) async {
          final wire = await SavedFactsWire.start(tester, failList: true);
          await pumpOwnProfileApp(
            tester,
            wire: wire,
            size: _phone,
            locale: locale,
          );
          await openMyFacts(tester, locale: locale);

          final l10n = lookupL10n(locale);
          expect(wire.sent, contains('BeaconFactCardSavedList'));
          // Either the plain error line or the shared load-error panel.
          expect(
            find.byWidgetPredicate(
              (w) =>
                  w is ScreenLoadErrorPanel ||
                  w is Text && w.data == l10n.errorGenericAction,
            ),
            findsOneWidget,
          );
          expect(
            find.textContaining(l10n.beaconRoomFactCardActionSave),
            findsNothing,
          );
        },
      );
    }
  });
}
