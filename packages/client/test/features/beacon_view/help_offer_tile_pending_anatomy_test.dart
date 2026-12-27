import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/test_ids.dart';

import 'help_offer_author_seen_test_support.dart'
    show AuthorSeenProfileCubitStub;
import 'help_offer_tile_anatomy_test_support.dart';
import 'people_section_finders.dart';

const _author = Profile(id: 'author', displayName: 'Request Author');
const _offerer = Profile(id: 'driver', displayName: 'Volunteer');
const _message = 'I can drive on Saturday';
final _tile = find.byType(HelpOfferTile);
final _accept = find.byKey(TestIds.key(TestIds.helpOfferAccept(_offerer.id)));
final _decline = find.byKey(TestIds.key(TestIds.helpOfferDecline(_offerer.id)));
final _editRole = find.byKey(
  TestIds.key(TestIds.helpOfferRoleLabelEdit(_offerer.id)),
);

Finder _tileText(String text) =>
    inside(_tile, find.text(text, findRichText: true));

Future<void> _pumpTile(
  WidgetTester tester, {
  String? roleLabel,
  bool admitted = false,
  bool directForward = false,
  Locale locale = const Locale('en'),
  Size size = const Size(390, 844),
  Brightness brightness = Brightness.light,
  VoidCallback? onAccept,
  VoidCallback? onDecline,
  VoidCallback? onEditRole,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final sent = DateTime.utc(2026, 10);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: brightness == Brightness.light
          ? TenturaTheme.light()
          : TenturaTheme.dark(),
      home: MultiBlocProvider(
        providers: [
          BlocProvider<ProfileCubit>.value(
            value: AuthorSeenProfileCubitStub(_author),
          ),
          BlocProvider(create: (_) => ScreenCubit.local()),
        ],
        child: Scaffold(
          body: SingleChildScrollView(
            child: HelpOfferTile(
              helpOffer: TimelineHelpOffer(
                user: _offerer,
                message: _message,
                createdAt: sent,
                updatedAt: sent,
                roleLabel: roleLabel,
                roomAccess: admitted
                    ? RoomAccessBits.admitted
                    : RoomAccessBits.none,
                isDirectAuthorForward: directForward,
              ),
              beaconId: 'request',
              beaconAuthor: _author,
              beaconAuthorId: _author.id,
              isAuthorView: true,
              viewerIsAuthor: true,
              peopleTagsEnabled: false,
              onAccept: admitted ? null : onAccept ?? () {},
              onDecline: admitted ? null : onDecline ?? () {},
              onEditRole: onEditRole,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(_tileText(_offerer.displayName), findsOneWidget);
}

void main() {
  testWidgets('pending offers only show the role field when it has a value', (
    tester,
  ) async {
    final seen = <String?, (int, int, int)>{};
    for (final role in [null, '', 'Driver']) {
      await _pumpTile(tester, roleLabel: role);
      seen[role] = (
        inside(_tile, find.textContaining('Role')).evaluate().length,
        _tileText('No role yet').evaluate().length,
        _tileText('Role: Driver').evaluate().length,
      );
    }
    expect(seen, {null: (0, 0, 0), '': (0, 0, 0), 'Driver': (1, 0, 1)});
  });

  for (final (locale, wording) in const [
    (Locale('en'), 'Forwarded by you'),
    (Locale('ru'), 'Вы переслали лично'),
  ]) {
    testWidgets('${locale.languageCode}: a direct forward is plain metadata', (
      tester,
    ) async {
      await _pumpTile(
        tester,
        locale: locale,
        directForward: true,
        size: const Size(1440, 900),
      );
      final meta = inside(
        _tile,
        find.textContaining(wording, findRichText: true),
      );
      expect(meta, findsOneWidget);
      expect(_tileText(_message), findsOneWidget);
      expect(
        find.ancestor(
          of: meta,
          matching: inside(
            _tile,
            find.byWidgetPredicate(
              (widget) => widget is Chip || widget is RawChip,
            ),
          ),
        ),
        findsNothing,
      );
      final decorations = inside(
        _tile,
        find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).color != null,
        ),
      );
      // Do not mistake the shared card background for a chip around the text.
      final cardAncestors = find
          .ancestor(
            of: _tileText(_message),
            matching: decorations,
          )
          .evaluate()
          .toSet();
      expect(
        find
            .ancestor(of: meta, matching: decorations)
            .evaluate()
            .toSet()
            .difference(cardAncestors),
        isEmpty,
        reason: 'Forward provenance must not have a dedicated chip background',
      );
    });
  }

  for (final size in const [Size(390, 844), Size(1440, 900)]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        '${size.width.toInt()} px ${brightness.name}: the pending message is inset and Accept uses attention colours',
        (tester) async {
          await _pumpTile(tester, size: size, brightness: brightness);
          final message = _tileText(_message);
          expect(message, findsOneWidget);
          expect(tester.widget(_accept), isA<FilledButton>());
          expect(inside(_accept, find.text('Accept')), findsOneWidget);
          expect(tester.takeException(), isNull);
          expect(
            (
              messageInsets: find
                  .ancestor(
                    of: message,
                    matching: inside(_tile, find.byType(TenturaInsetBox)),
                  )
                  .evaluate()
                  .length,
              acceptColors: filledButtonColors(tester, _accept),
            ),
            (
              messageInsets: 1,
              acceptColors: attentionButtonColors(tester.element(_accept)),
            ),
          );
        },
      );
    }
  }

  testWidgets('Accept and outlined Decline each invoke their own action once', (
    tester,
  ) async {
    var accepts = 0;
    var declines = 0;
    await _pumpTile(
      tester,
      onAccept: () => accepts++,
      onDecline: () => declines++,
    );
    expect(inside(_decline, find.text('Decline')), findsOneWidget);
    await tester.tap(_accept);
    await tester.pumpAndSettle();
    expect((accepts, declines), (1, 0));
    await tester.tap(_decline);
    await tester.pumpAndSettle();
    expect((accepts, declines), (1, 1));
    expect(tester.widget(_decline), isA<OutlinedButton>());
  });

  testWidgets(
    'Edit role works for an admitted helper but is hidden on an empty pending offer',
    (
      tester,
    ) async {
      var edits = 0;
      await _pumpTile(
        tester,
        admitted: true,
        roleLabel: '',
        onEditRole: () => edits++,
      );
      expect(_editRole, findsNothing);
      await openPersonCardMenu(tester);
      expect(inside(_editRole, find.text('Set a role')), findsOneWidget);
      await tester.tap(_editRole);
      await tester.pumpAndSettle();
      expect(edits, 1);

      await _pumpTile(
        tester,
        admitted: true,
        roleLabel: 'Driver',
        onEditRole: () => edits++,
      );
      await openPersonCardMenu(tester);
      expect(inside(_editRole, find.text('Edit role')), findsOneWidget);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      await _pumpTile(tester, roleLabel: '', onEditRole: () => edits++);
      await openPersonCardMenu(tester);
      expect(_editRole, findsNothing);
    },
  );
}
