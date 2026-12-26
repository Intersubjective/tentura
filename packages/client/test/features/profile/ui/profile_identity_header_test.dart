import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/ui/widget/profile_body.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_view_body.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';

import '../../../support/phone_surface.dart';
import '../../../support/profile_screen_harness.dart';
import '../../../support/typography_expectations.dart';

const _profile = Profile(
  id: 'U-profile',
  displayName: 'Ada',
  description: 'I fix bicycles.',
  sharesActiveContext: true,
);

Future<void> _pumpBody(
  WidgetTester tester, {
  required bool own,
  Profile profile = _profile,
  Locale locale = const Locale('en'),
  bool dark = false,
}) async {
  final viewer = LoadedOwnProfile(
    own ? profile : const Profile(id: 'U-viewer'),
  );
  final other = LoadedOtherProfile(profile);
  addTearDown(viewer.close);
  addTearDown(other.close);
  await tester.pumpWidget(
    profileTestApp(
      viewer: viewer,
      locale: locale,
      dark: dark,
      home: BlocProvider<ProfileViewCubit>.value(
        value: other,
        child: Scaffold(
          body: CustomScrollView(
            slivers: [
              if (own)
                ProfileBody(profile: profile, profileCubit: viewer)
              else
                const ProfileViewBody(peopleTagsEnabled: false),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder get _avatar => find.byWidgetPredicate(
  (widget) =>
      widget is TenturaAvatar && widget.sizeBucket == TenturaAvatarSize.big,
);

void main() {
  for (final own in [false, true]) {
    group(own ? 'Own identity' : 'Other person’s identity', () {
      testWidgets('the body uses one shared hero for the big avatar', (
        tester,
      ) async {
        await _pumpBody(tester, own: own);
        final body = find.byType(own ? ProfileBody : ProfileViewBody);
        expect(inside(body, identityHeader), findsOneWidget);
        expect(inside(identityHeader, _avatar), findsOneWidget);
        if (own) {
          final bigAvatars = inside(
            body,
            find.byWidgetPredicate(
              (widget) =>
                  widget is SelfAwareAvatar &&
                  widget.sizeBucket == TenturaAvatarSize.big,
            ),
          );
          for (final element in bigAvatars.evaluate()) {
            expect(
              element.findAncestorWidgetOfExactType<ProfileBody>(),
              isNotNull,
            );
            expect(
              inside(identityHeader, find.byWidget(element.widget)),
              findsOneWidget,
            );
          }
        }
      });

      for (final (size, avatarSize) in [
        (const Size(390, 844), 64.0),
        (const Size(1440, 900), 120.0),
      ]) {
        for (final dark in [false, true]) {
          testWidgets(
            'the ${size.width.toInt()}px ${dark ? 'dark' : 'light'} hero pairs a $avatarSize avatar with a detail title above the bio',
            (tester) async {
              useProfileViewport(tester, size);
              await _pumpBody(tester, own: own, dark: dark);
              expect(tester.getSize(_avatar), Size.square(avatarSize));
              final bio = find.text(_profile.description, findRichText: true);
              expect(bio, findsOneWidget);
              expect(
                tester.getTopLeft(bio).dy,
                greaterThan(tester.getBottomLeft(_avatar).dy),
              );
              final name = find.text(_profile.displayName);
              expect(name, findsOneWidget);
              expect(
                tester.widget<Text>(name).style,
                TenturaText.detailTitle(tester.element(name)),
              );
            },
          );
        }
      }

      testWidgets(
        'a 40-character Russian name fits the hero on a phone at 130% text size',
        (tester) async {
          useProfileViewport(tester, const Size(375, 667), scale: 1.3);
          final profile = _profile.copyWith(
            displayName: 'Александр Александрович Константиновский',
          );
          await _pumpBody(
            tester,
            own: own,
            profile: profile,
            locale: const Locale('ru'),
          );
          expect(tester.takeException(), isNull);
          expect(find.text(profile.shownName).hitTestable(), findsOneWidget);
        },
      );
      // A phone never breaks a name inside a word: the title steps down, then
      // moves below the avatar.
      for (final (name, scale, stacked) in [
        ('Максим Преображенский', 1.0, false),
        ('Анна Константинопольская-Ли', 1.0, false),
        ('Анна Константинопольская-Ли', 1.3, false),
        ('Анна Константинопольская-Ли', 2.0, true),
      ]) {
        testWidgets('«$name» keeps its words whole on a phone at $scale text', (
          tester,
        ) async {
          await tester.runAsync(loadBundledBodyFont);
          useProfileViewport(tester, kPhoneSurface, scale: scale);
          await _pumpBody(
            tester,
            own: own,
            profile: _profile.copyWith(displayName: name),
            locale: const Locale('ru'),
          );
          expect(tester.takeException(), isNull);
          final title = find.text(name);
          final paragraph = tester.renderObject<RenderParagraph>(
            inside(title, find.byType(RichText)),
          );
          var offset = 0;
          for (final word in name.split(RegExp(r'\s+|(?<=-)'))) {
            final start = name.indexOf(word, offset);
            offset = start + word.length;
            final lines = paragraph
                .getBoxesForSelection(
                  TextSelection(baseOffset: start, extentOffset: offset),
                )
                .map((box) => box.top.round())
                .toSet();
            expect(lines, hasLength(1), reason: '«$word» is on one line');
          }
          expect(
            tester.getTopLeft(title).dx,
            stacked
                ? tester.getTopLeft(_avatar).dx
                : greaterThan(tester.getTopRight(_avatar).dx),
          );
        });
      }

      testWidgets(
        'membership and online presence share a line; unknown presence leaves no separator',
        (tester) async {
          const locale = Locale('en');
          final online = lookupL10n(locale).chatPresenceOnline;
          final joined = _profile.copyWith(joinedAt: DateTime.now().toUtc());
          final since = find.textContaining('On Tentura since');
          await _pumpBody(tester, own: own, profile: joined);
          expect(since, findsOneWidget);
          expect(tester.widget<Text>(since).data, isNot(contains(' · ')));
          expect(find.text(online), findsNothing);

          await _pumpBody(
            tester,
            own: own,
            profile: joined.copyWith(presenceStatus: UserPresenceStatus.online),
          );
          expect(since, findsOneWidget);
          expect(tester.widget<Text>(since).data, endsWith(' · $online'));
          expect(
            find.text(online),
            findsNothing,
            reason: 'Presence is not a second standalone line.',
          );
        },
      );
    });
  }

  testWidgets('the signed-in user’s hero avatar has no self ring', (
    tester,
  ) async {
    await _pumpBody(tester, own: true);
    expect(_avatar, findsOneWidget);
    final ring = find.byType(TenturaAvatarRing);
    expect(inside(_avatar, ring), findsNothing);
    expect(find.ancestor(of: _avatar, matching: ring), findsNothing);
    expect(tester.widget<TenturaAvatar>(_avatar).isSelf, isTrue);
  });
}
