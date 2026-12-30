import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/domain/capability/friend_context.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/capability/ui/widget/network_person_card.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/presence_avatar.dart';
import 'package:tentura_root/domain/enums.dart';

import '../../support/min_interactive_hit.dart';
import '../../support/people_section_expectations.dart';
import '../../support/typography_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

class _FakeProfileCubit implements ProfileCubit {
  _FakeProfileCubit(Profile profile) : _state = ProfileState(profile: profile);

  final ProfileState _state;

  @override
  ProfileState get state => _state;

  @override
  Stream<ProfileState> get stream => Stream.value(_state);

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePresenceCubit implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream => Stream.value(state);

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingScreenCubit extends ScreenCubit {
  _RecordingScreenCubit() : super(FakeUiEffectPort());

  final openedProfiles = <(String, String?)>[];

  @override
  void showProfile(String id, {String? entry}) =>
      openedProfiles.add((id, entry));
}

Widget _wrap({
  required Profile profile,
  bool selected = false,
  Profile viewer = const Profile(id: 'me', displayName: 'Me'),
  NetworkPersonCard? personCard,
  ScreenCubit? screen,
  double textScale = 1,
  Locale locale = const Locale('en'),
}) {
  final card = personCard ?? NetworkPersonCard(profile: profile);
  return MaterialApp(
    locale: locale,
    theme: TenturaTheme.light(),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: TenturaResponsiveScope(
      child: MultiBlocProvider(
        providers: [
          BlocProvider<ProfileCubit>.value(value: _FakeProfileCubit(viewer)),
          BlocProvider<PresenceCubit>.value(value: _FakePresenceCubit()),
          if (screen == null)
            BlocProvider(create: (_) => ScreenCubit.local())
          else
            BlocProvider<ScreenCubit>.value(value: screen),
        ],
        child: Scaffold(
          body: selected
              ? TenturaListDetailSelection(
                  selectedId: profile.id,
                  child: card,
                )
              : card,
        ),
      ),
    ),
  );
}

/// The capability cues a person row once showed.
const _retiredCues = {
  'en': [
    'Helped with: a',
    'Offered help: b',
    'Often forwarded for: c',
    'My tags: neighbors',
  ],
  'ru': [
    'Помог с: a',
    'Предлагает помощь: b',
    'Часто пересылаю для: c',
    'Мои теги: neighbors',
  ],
};

void main() {
  testWidgets('the selected person uses the shared row selection fill', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        profile: const Profile(id: 'U-peer', displayName: 'Alice'),
        selected: true,
      ),
    );
    await tester.pumpAndSettle();

    final row = find.byType(TenturaListRow);
    expect(row, findsOneWidget);
    expect(tester.widget<TenturaListRow>(row).selected, isTrue);
    final fill = tester.element(row).tt.selection;
    expect(
      find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (widget) => widget is Material && widget.color == fill,
        ),
      ),
      findsOneWidget,
    );
  });

  group('Person rows keep titles, context, and actions distinct', () {
    testWidgets('uses one title with the nickname and muted canonical label', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          profile: const Profile(
            id: 'U-peer',
            contactName: 'Lena',
            handle: 'lena_k',
          ),
        ),
      );
      await tester.pumpAndSettle();

      final title = _inlineTitle('Lena', '@lena_k');
      expect(title, findsOneWidget);
      expect(find.text('@lena_k'), findsNothing);
      expect(find.text('No trust yet'), findsOneWidget);
      final paragraph = tester.renderObject<RenderParagraph>(title);
      final plain = paragraph.text.toPlainText();
      final name = _styleAt(paragraph.text, plain.indexOf('Lena'));
      final secondary = _styleAt(paragraph.text, plain.indexOf('@lena_k'));
      final context = tester.element(title);
      final expected = TenturaText.titleSmall(context.tt.text);
      expect(name.fontSize, expected.fontSize);
      expect(name.height, expected.height);
      expect(name.fontWeight, FontWeight.w600);
      expect(secondary.color, Theme.of(context).colorScheme.onSurfaceVariant);

      await tester.pumpWidget(
        _wrap(
          profile: const Profile(
            id: 'U-peer',
            contactName: 'Mom',
            displayName: 'Alice',
            handle: 'alice',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(_inlineTitle('Mom', 'Alice · @alice'), findsOneWidget);
      expect(find.text('No trust yet'), findsOneWidget);
    });

    testWidgets('a missing display name keeps the no-name title and handle', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          profile: const Profile(id: 'U-peer', handle: 'alice'),
        ),
      );
      await tester.pumpAndSettle();

      expect(_inlineTitle('No name', '@alice'), findsOneWidget);
      expect(find.text('@alice'), findsNothing);
    });

    testWidgets(
      'truncates the inline canonical label before the name at 320 px',
      (tester) async {
        const name = 'Lena Petrova';
        const secondary = '@lena_petrova_with_a_very_long_handle';
        await tester.binding.setSurfaceSize(const Size(320, 667));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.runAsync(loadBundledBodyFont);
        await tester.pumpWidget(
          _wrap(
            profile: const Profile(
              id: 'U-peer',
              contactName: name,
              handle: 'lena_petrova_with_a_very_long_handle',
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final title = _inlineTitle(name, secondary);
        expect(title, findsOneWidget);
        final paragraph = tester.renderObject<RenderParagraph>(title);
        final plain = paragraph.text.toPlainText();
        final nameStart = plain.indexOf(name);
        final labelStart = plain.indexOf(secondary);
        expect(labelStart, greaterThanOrEqualTo(nameStart + name.length));
        expect(paragraph.overflow, TextOverflow.ellipsis);
        expect(paragraph.maxLines, 1);
        expect(
          _glyphBoxes(paragraph, nameStart + name.length - 1),
          isNotEmpty,
          reason: 'The final letter of the name is still laid out',
        );
        expect(
          _glyphBoxes(paragraph, labelStart),
          isNotEmpty,
          reason: 'The canonical label starts on the same line',
        );
        expect(
          _glyphBoxes(paragraph, labelStart + secondary.length - 1),
          isEmpty,
          reason: 'The canonical label, not the name, loses its tail',
        );
      },
    );

    testWidgets(
      'a 72 px People row grows with text and keeps menu and profile taps separate',
      (tester) async {
        await tester.runAsync(loadBundledBodyFont);
        final screen = _RecordingScreenCubit();
        addTearDown(screen.close);
        const peer = Profile(id: 'U-peer', displayName: 'Lena');
        const card = NetworkPersonCard(profile: peer);
        final row = find.descendant(
          of: find.byType(NetworkPersonCard),
          matching: find.byType(TenturaListRow),
        );
        await tester.pumpWidget(
          _wrap(profile: peer, personCard: card, screen: screen),
        );
        await tester.pumpAndSettle();
        expect(row, findsOneWidget);
        expect(_rowCopy(), ['Lena', 'No trust yet']);
        final avatar = find.byType(PresenceAvatar);
        expect(tester.getSize(avatar), const Size(40, 40));
        expect(
          tester.getTopLeft(avatar).dx,
          lessThan(tester.getTopLeft(find.text('Lena')).dx),
        );
        expect(peer.canonicalSecondaryLabel, isEmpty);
        final nameOnly = find.descendant(
          of: row,
          matching: find.text('Lena', findRichText: true),
        );
        expect(nameOnly, findsOneWidget);
        final normal = tester.getSize(row).height;

        await tester.tap(find.byType(PersonMenuButton));
        await tester.pumpAndSettle();
        final item = find.text(
          lookupL10n(const Locale('en')).peopleTagsAddToTag,
        );
        expect(item, findsOneWidget);
        expect(screen.openedProfiles, isEmpty);
        Navigator.of(tester.element(item)).pop();
        await tester.pumpAndSettle();
        await tester.tap(find.text('Lena'));
        expect(screen.openedProfiles, [(peer.id, kProfileEntryPeople)]);

        await tester.pumpWidget(
          _wrap(profile: peer, personCard: card, screen: screen, textScale: 2),
        );
        await tester.pumpAndSettle();
        final enlarged = tester.getSize(row).height;
        expect(tester.takeException(), isNull);
        expect(normal, greaterThanOrEqualTo(72));
        expect(enlarged, greaterThan(normal));

        // Minimum height also applies when the row has no context at all.
        const me = Profile(id: 'me', displayName: 'Ada');
        await tester.pumpWidget(_wrap(profile: me, viewer: me, screen: screen));
        await tester.pumpAndSettle();
        expect(_rowCopy(), ['You']);
        expect(tester.getSize(row).height, greaterThanOrEqualTo(72));
      },
    );

    testWidgets(
      'the People row overflow menu keeps a 48 dp hit dispatch on a 320 px phone',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 667));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.runAsync(loadBundledBodyFont);
        const peer = Profile(id: 'U-peer', displayName: 'Lena');
        await tester.pumpWidget(
          _wrap(profile: peer, personCard: const NetworkPersonCard(profile: peer)),
        );
        await tester.pumpAndSettle();
        final menu = find.byType(PersonMenuButton);
        expectMinInteractiveHitDispatch(tester, menu);
        await tapNearBottomEdge(tester, menu);
        await tester.pumpAndSettle();
        expect(
          find.text(lookupL10n(const Locale('en')).peopleTagsAddToTag),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '320 px People row body and overflow menu answer bottom-edge taps',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 667));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.runAsync(loadBundledBodyFont);
        const peer = Profile(id: 'U-peer', displayName: 'Lena');
        final screen = _RecordingScreenCubit();
        await tester.pumpWidget(
          _wrap(profile: peer, personCard: const NetworkPersonCard(profile: peer), screen: screen),
        );
        await tester.pumpAndSettle();
        final row = find.byType(NetworkPersonCard);
        final name = find.descendant(
          of: row,
          matching: find.text('Lena', findRichText: true),
        );
        await tapNearBottomEdge(tester, name);
        await tester.pumpAndSettle();
        expect(screen.openedProfiles, [(peer.id, kProfileEntryPeople)]);
        expect(
          find.text(lookupL10n(const Locale('en')).peopleTagsAddToTag),
          findsNothing,
        );

        screen.openedProfiles.clear();
        final menu = find.byType(PersonMenuButton);
        await tapNearBottomEdge(tester, menu);
        await tester.pumpAndSettle();
        expect(
          find.text(lookupL10n(const Locale('en')).peopleTagsAddToTag),
          findsOneWidget,
        );
        expect(screen.openedProfiles, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'the self row keeps You and the handle but hides every other context',
      (tester) async {
        const me = Profile(id: 'me', displayName: 'Ada', handle: 'ada');
        final l10n = lookupL10n(const Locale('en'));
        const inviteReason = 'Joined via your invite · 1d ago';
        await tester.pumpWidget(
          _wrap(
            profile: me,
            viewer: me,
            personCard: NetworkPersonCard(
              profile: me,
              trustLineOverride: inviteReason,
              friendContext: const FriendContext(activeForwardsToCount: 2),
            ),
          ),
        );
        await tester.pumpAndSettle();
        for (final forbidden in [
          inviteReason,
          l10n.trustSentenceNone,
          ..._retiredCues['en']!,
          l10n.friendContextInboxShort(2),
        ]) {
          expect(
            _personText(forbidden),
            findsNothing,
            reason: 'Self rows hide "$forbidden"',
          );
        }
        expect(_rowCopy(), [matches(r'^You.*@ada$')]);
      },
    );

    for (final (language, size, scale) in [
      ('en', const Size(390, 844), 1.0),
      ('ru', const Size(375, 667), 1.3),
    ]) {
      final locale = Locale(language);
      final l10n = lookupL10n(locale);
      const peer = Profile(
        id: 'U-peer',
        displayName: 'Lena',
        myVote: 1,
        isMutualFriend: true,
        subjectExplicitlyTrustsViewer: true,
      );
      final viewerOnly = peer.copyWith(
        isMutualFriend: false,
        subjectExplicitlyTrustsViewer: false,
      );
      const counts = FriendContext(
        activeForwardsToCount: 2,
        coInvolvedBeaconsCount: 3,
      );
      final reason = l10n.friendsPeopleNewReasonInvite(
        l10n.relativeTimeDaysAgo(1),
      );
      final suffix = l10n.relativeTimeHoursAgo(15);
      final trust = '${l10n.trustSentenceMutual} · $suffix';
      final contextCandidates = [
        l10n.personReachViewerOnly,
        reason,
        ..._retiredCues[language]!,
        l10n.friendContextInboxShort(2),
        l10n.friendContextSharedShort(3),
        ' · $suffix',
        l10n.trustSentenceOneWayOut,
        '${l10n.trustSentenceOneWayOut} · $suffix',
        l10n.trustSentenceMutual,
        trust,
      ];
      final cases = [
        (
          'reach text wins over all other context',
          NetworkPersonCard(
            profile: viewerOnly,
            trustLineOverride: reason,
            friendContext: counts,
            interactionTimeSuffix: suffix,
          ),
          [l10n.personReachViewerOnly],
        ),
        (
          'New reason wins over counts',
          NetworkPersonCard(
            profile: peer,
            trustLineOverride: reason,
            friendContext: counts,
            interactionTimeSuffix: suffix,
          ),
          [reason],
        ),
        (
          'counts are the only context, with no capability cue',
          const NetworkPersonCard(
            profile: peer,
            friendContext: counts,
            peopleTagsEnabled: false,
          ),
          [
            l10n.friendContextInboxShort(2),
            l10n.friendContextSharedShort(3),
          ],
        ),
        (
          'counts and interaction share one line instead of trust',
          NetworkPersonCard(
            profile: peer,
            friendContext: counts,
            interactionTimeSuffix: suffix,
            peopleTagsEnabled: false,
          ),
          [
            l10n.friendContextInboxShort(2),
            l10n.friendContextSharedShort(3),
            ' · $suffix',
          ],
        ),
        (
          'fallback trust and interaction stay on one line',
          NetworkPersonCard(profile: peer, interactionTimeSuffix: suffix),
          [trust],
        ),
      ];
      for (final (behavior, card, contextCopy) in cases) {
        testWidgets('$behavior ($language)', (tester) async {
          await tester.runAsync(loadBundledBodyFont);
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          await tester.pumpWidget(
            _wrap(
              profile: card.profile,
              personCard: card,
              textScale: contextCopy.singleOrNull == trust ? 2 : scale,
              locale: locale,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          for (final forbidden in contextCandidates.where(
            (copy) => !contextCopy.contains(copy),
          )) {
            expect(
              _personText(forbidden),
              findsNothing,
              reason: 'The chosen context suppresses "$forbidden"',
            );
          }
          expect(_rowCopy(), ['Lena', ...contextCopy]);
          final nameBottom = tester.getBottomLeft(find.text('Lena')).dy;
          final inviteSubtitle = behavior.startsWith('New reason');
          double? baseline;
          for (final line in contextCopy) {
            final text = find.text(line);
            expect(text, findsOneWidget);
            expect(
              tester.getTopLeft(text).dy,
              greaterThanOrEqualTo(nameBottom),
            );
            final paragraph = tester.renderObject<RenderParagraph>(text);
            if (inviteSubtitle) {
              expect(
                paragraph.didExceedMaxLines,
                isFalse,
                reason: 'Invite subtitle must not ellipsize',
              );
              continue;
            }
            final (lineHeight, lineBaseline) = _singleLineMetrics(paragraph);
            final textBaseline = tester.getTopLeft(text).dy + lineBaseline;
            baseline ??= textBaseline;
            expect(
              textBaseline,
              closeTo(baseline, 1),
              reason: 'All context text shares one baseline',
            );
            expect(
              paragraph.size.height,
              lessThanOrEqualTo(lineHeight + 1),
              reason: 'Context must not wrap to a second line',
            );
          }
        });
      }
    }
  });
}

Finder _personText(String text) => find.descendant(
  of: find.byType(NetworkPersonCard),
  matching: find.text(text, findRichText: true),
);

Finder _inlineTitle(String name, String secondary) => find.descendant(
  of: find.byType(NetworkPersonCard),
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is RichText &&
        widget.text.toPlainText().startsWith(name) &&
        widget.text.toPlainText().endsWith(secondary),
  ),
);

List<String> _rowCopy() => personRowCopy(find.byType(NetworkPersonCard));

TextStyle _styleAt(InlineSpan span, int offset, [TextStyle? inherited]) {
  final effective = (inherited ?? const TextStyle()).merge(span.style);
  if (span is! TextSpan) return effective;
  var childOffset = offset - (span.text?.length ?? 0);
  if (childOffset < 0) return effective;
  for (final child in span.children ?? const <InlineSpan>[]) {
    final length = child.toPlainText(includeSemanticsLabels: false).length;
    if (childOffset < length) return _styleAt(child, childOffset, effective);
    childOffset -= length;
  }
  throw StateError('Offset is outside the title');
}

List<TextBox> _glyphBoxes(RenderParagraph paragraph, int offset) =>
    paragraph.getBoxesForSelection(
      TextSelection(baseOffset: offset, extentOffset: offset + 1),
    );

(double, double) _singleLineMetrics(RenderParagraph paragraph) {
  final painter = TextPainter(
    text: paragraph.text,
    textDirection: paragraph.textDirection,
    textScaler: paragraph.textScaler,
    maxLines: 1,
  )..layout(maxWidth: paragraph.size.width);
  final metrics = (painter.height, painter.computeLineMetrics().first.baseline);
  painter.dispose();
  return metrics;
}
