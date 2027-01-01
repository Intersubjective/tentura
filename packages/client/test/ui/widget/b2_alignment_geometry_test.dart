@Tags(['repo-files'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/features/capability/ui/widget/network_person_card.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/ui/widget/post_feed_card.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/presenter/beacon_phase_presenter.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/beacon_request_preview_identity.dart';
import 'package:tentura/ui/widget/presence_avatar.dart';
import 'package:tentura/ui/util/relative_time.dart';

import '../../features/friends/people_root_chrome_test.dart'
    show withPeopleRowProviders;
import '../../support/alignment_expectations.dart';
import '../../support/typography_expectations.dart';

const _personGroup = Key('people group');
const _published = Key('published post');
const _draft = Key('draft post');
const _heading = Key('people heading');

/// The sheet supplies the screen gutters, not a Padding in the fixture. The
/// section header, card, and row each own a different part of the spacing.
Widget _content(Locale locale, bool multiline) {
  final ru = locale.languageCode == 'ru';
  final name = ru ? 'Анна' : 'Anna';
  final detail = ru ? 'Соседи' : 'Neighbours';
  final secondLine = ru ? 'Достопримечательности' : 'Neighbourhood';
  String copy(String first) => multiline ? '$first\n$secondLine' : first;
  final now = DateTime.now();
  final request = Beacon(
    id: 'Brequest0001',
    createdAt: now,
    updatedAt: now,
    title: copy(ru ? 'Лестница' : 'Ladder'),
  );
  final author = Profile(id: 'Uauthor00001', displayName: copy(name));
  final excerpt = copy(ru ? 'Встреча в субботу' : 'Meet on Saturday');
  final open = ru ? 'Открыт' : 'Open';
  final action = ru ? 'Предложение' : 'View offer';
  return TenturaSheetBody(
    header: TenturaSheetHeader(
      title: copy(ru ? 'Участники' : 'Members'),
      subtitle: detail,
      leading: const Icon(Icons.people_outline),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BeaconCardShell(
          onTap: () {},
          footer: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TenturaTextAction(label: action, onPressed: () {}),
          ),
          child: BeaconRequestPreviewIdentity(
            currentUserId: author.id,
            showDescription: true,
            data: BeaconRequestPreviewData(
              beaconId: request.id,
              title: request.title,
              description: copy(ru ? 'На выходные' : 'For the weekend'),
              status: request.status,
              coverSource: BeaconCoverSource.photo,
              phaseStatus: BeaconPhaseStatusPresentation(
                slot1: open,
                slot1Tone: TenturaTone.neutral,
              ),
            ),
            trailing: BeaconOverflowMenu(beacon: request, onEdit: () {}),
          ),
        ),
        TenturaSectionHeader(
          spacing: SectionSpacing.separated,
          key: _heading,
          label: copy(ru ? 'Люди' : 'People'),
          subtitle: copy(detail),
          count: 1,
          trailing: IconButton(
            onPressed: () {},
            icon: const Icon(Icons.info_outline),
          ),
        ),
        TenturaTechCard(
          key: _personGroup,
          padding: EdgeInsets.zero,
          child: withPeopleRowProviders(
            NetworkPersonCard(
              profile: Profile(
                id: author.id,
                displayName: multiline ? secondLine : name,
                handle: multiline ? 'anna' : '',
              ),
              // Exercise the default trust line and the optional context line.
              trustLineOverride: multiline ? '$detail · $secondLine' : null,
            ),
          ),
        ),
        for (final draft in [false, true])
          PostFeedCard(
            key: draft ? _draft : _published,
            post: PostSummary(
              id: draft ? 'Bdraft000001' : 'Bpost0000001',
              authorId: author.id,
              authorName: author.displayName,
              rootExcerpt: excerpt,
              lastActivityAt: now,
              isAuthor: true,
              status: draft ? BeaconStatus.draft : BeaconStatus.open,
            ),
            now: now,
            onOpen: () {},
          ),
      ],
    ),
  );
}

Finder _in(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

/// Return physical rectangles for the independent RTL reflection check.
Future<Map<String, Rect>> _measure(
  WidgetTester tester,
  Size size,
  bool rtl,
  bool multiline,
  List<String> differences,
) async {
  final actions = <String, Finder>{};
  final sheet = find.byType(TenturaSheetHeader);
  final header = find.byKey(_heading);
  final request = find.byType(BeaconCardShell);
  final person = find.byType(NetworkPersonCard);
  final post = find.byKey(_published);
  final draft = find.byKey(_draft);
  final tt = tester.element(sheet).tt;
  final gutter = tt.screenHPadding;
  expect(
    gutter,
    size.width < 600
        ? 16
        : size.width < 840
        ? 24
        : 32,
  );
  final cardInset = tt.cardPadding.left;
  final bounds = Offset.zero & size;
  for (final slot in [
    header,
    request,
    find.byKey(_personGroup),
    person,
    post,
    draft,
  ]) {
    expectGutters(bounds, tester.getRect(slot), gutter);
  }
  final measured = <String, Rect>{};
  Rect slot(String name, Finder finder) =>
      measured[name] = tester.getRect(finder);
  double start(Rect r) => rtl ? size.width - r.right : r.left;
  double end(Rect r) => rtl ? r.left : size.width - r.right;
  void near(double actual, double expected, String description) {
    if ((actual - expected).abs() > .5) {
      differences.add('$description: $actual instead of $expected');
    }
  }

  Rect action(String name, Finder finder, double inset, Rect text) {
    final rect = slot(name, finder);
    near(end(rect), inset, '$name end inset');
    expect(rect.overlaps(text), isFalse, reason: '$name overlaps $text');
    actions[name] = finder;
    return rect;
  }

  Rect pair(String name, Finder title, Finder subtitle) {
    final first = slot('$name title', title);
    final last = slot('$name subtitle', subtitle);
    near(start(first), start(last), '$name text starts');
    final lines = baselines(tester, title);
    // The People name is single-line with an ellipsis even in the long fixture.
    if (name != 'person' || !multiline) {
      expect(
        lines.length,
        multiline ? greaterThan(1) : equals(1),
        reason: name,
      );
    }
    expect(
      firstBaseline(tester, subtitle),
      greaterThan(lines.last),
      reason: name,
    );
    expect(first.bottom, lessThanOrEqualTo(last.top), reason: name);
    return first.expandToInclude(last);
  }

  void leading(
    String name,
    Finder finder,
    Rect text, {
    required bool centered,
    bool inCard = true,
  }) {
    final rect = slot(name, finder);
    near(start(rect), gutter + (inCard ? cardInset : 0), '$name start inset');
    near(
      centered ? rect.center.dy : rect.top,
      centered ? text.center.dy : text.top,
      '$name vertical alignment',
    );
    near(
      start(text) - start(rect) - rect.width,
      inCard ? tt.avatarTextGap : tt.iconTextGap,
      '$name text gap',
    );
  }

  for (final body in [person, request, post, draft]) {
    final tap = _in(body, find.byType(InkWell)).first;
    expect(
      tester.getSize(tap).height,
      greaterThanOrEqualTo(kMinInteractiveDimension),
    );
  }
  final sheetLabels = _in(sheet, find.byType(Text));
  final sheetText = pair('sheet', sheetLabels.first, sheetLabels.at(1));
  leading(
    'sheet icon',
    find.byIcon(Icons.people_outline),
    sheetText,
    centered: true,
    inCard: false,
  );
  final close = action(
    'close',
    find.byType(TenturaDismissButton),
    gutter / 2,
    sheetText,
  );
  near(
    sheetText.expandToInclude(close).top - tester.getRect(sheet).top,
    12,
    'sheet row gap',
  );

  final requests = _in(request, find.byType(BeaconRequestPreviewIdentity));
  final requestText = pair(
    'Request',
    _in(requests, find.byType(Text)).first,
    _in(requests, find.byType(Text)).at(1),
  );
  leading(
    'Request tile',
    find.byType(TenturaIdentityTileFrame),
    requestText,
    centered: false,
  );
  final menuFinder = find.byType(BeaconOverflowMenu);
  final menu = slot('Request menu', menuFinder);
  near(end(menu), gutter + cardInset, 'Request menu end inset');
  expect(
    tester.getSize(menuFinder),
    const Size.square(48),
    reason: 'Overflow keeps a 48 dp target',
  );
  final description = slot(
    'Request description',
    _in(requests, find.byType(Text)).last,
  );
  final identity = requestText
      .expandToInclude(measured['Request tile']!)
      .expandToInclude(menu);
  near(description.top - identity.bottom, 12, 'Request row gap');
  final footer = action(
    'Request footer',
    _in(request, find.byType(TenturaTextAction)),
    gutter + cardInset,
    requestText,
  );
  expect(footer.top, greaterThanOrEqualTo(description.bottom));

  final groupLabels = _in(header, find.byType(Text));
  final label = groupLabels.first;
  final count = _in(header, find.text('1'));
  final groupText = pair('section', label, groupLabels.last);
  final heading = groupText.expandToInclude(
    slot('count', _in(header, find.byType(TenturaCountBadge))),
  );
  final info = action(
    'section action',
    _in(header, find.byType(IconButton)),
    gutter,
    heading,
  );
  final fullHeading = heading.expandToInclude(info);
  near(start(groupText), gutter, 'section start');
  near(fullHeading.top - tester.getRect(request).bottom, 24, 'section gap');
  near(tester.getRect(person).top - fullHeading.bottom, 12, 'heading gap');
  final countY = firstBaseline(tester, count);
  final labelLines = baselines(tester, label);
  if (!labelLines.any((y) => (y - countY).abs() <= .5)) {
    differences.add('count baseline $countY not on a label line $labelLines');
  }

  final row = tester.widget<TenturaListRow>(
    _in(person, find.byType(TenturaListRow)),
  );
  final personText = pair(
    'person',
    find.byWidget(row.title),
    find.byWidget(row.subtitle!),
  );
  leading(
    'person avatar',
    _in(person, find.byType(PresenceAvatar)),
    personText,
    centered: true,
  );
  action(
    'person menu',
    find.byType(PersonMenuButton),
    gutter + cardInset,
    personText,
  );

  final l10n = L10n.of(tester.element(post))!;
  final summary = tester.widget<PostFeedCard>(post).post;
  // Meta line leads with the relative-time label (finding #1712).
  final relativeStamp = relativeOrDate(
    when: summary.lastActivityAt,
    now: summary.lastActivityAt,
    l10n: l10n,
  );
  final timestamp = _in(post, find.text(relativeStamp));
  final postText = pair(
    'Post',
    _in(post, find.text(summary.authorName)).first,
    timestamp,
  );
  leading(
    'Post avatar',
    _in(post, find.byType(TenturaAvatar)),
    postText,
    centered: false,
  );
  final excerpt = slot(
    'Post body',
    _in(post, find.textContaining(summary.rootExcerpt.split('\n').first)),
  );
  final head = measured['Post avatar']!.expandToInclude(
    tester.getRect(timestamp),
  );
  near(excerpt.top - head.bottom, 12, 'Post card gap');
  final open = find.ancestor(
    of: _in(post, find.text(l10n.postCardOpen)),
    matching: find.bySubtype<TextButton>(),
  );
  action(
    'Post open',
    open,
    gutter + cardInset,
    postText.expandToInclude(excerpt),
  );
  final draftText = slot(
    'draft body',
    _in(draft, find.textContaining(summary.rootExcerpt.split('\n').first)),
  );
  final more = action(
    'draft menu',
    _in(draft, find.byType(IconButton)),
    gutter + cardInset,
    draftText,
  );
  final edit = slot(
    'continue draft',
    _in(draft, find.bySubtype<FilledButton>()),
  );
  expect(edit.overlaps(more) || edit.overlaps(draftText), isFalse);
  actions['continue draft'] = _in(draft, find.bySubtype<FilledButton>());
  if (edit.bottom <= more.top) {
    near(end(edit), gutter + cardInset, 'wrapped draft action end');
  }
  // Measure geometry before moving the sheet. Reveal each target for the
  // hit test, then restore the scroll position for the reflected layout.
  for (final entry in actions.entries) {
    await Scrollable.ensureVisible(tester.element(entry.value), alignment: .5);
    await tester.pump();
    final missed = missedTargetEdges(tester, entry.value);
    if (missed.isNotEmpty) {
      differences.add('${entry.key} misses 48 dp target at $missed');
    }
  }
  Scrollable.of(tester.element(request)).position.jumpTo(0);
  await tester.pump();
  return measured;
}

void main() {
  setUpAll(loadBundledBodyFont);
  for (final size in const [
    Size(320, 568),
    Size(375, 667),
    Size(390, 844),
    Size(667, 375),
    Size(768, 1024),
    Size(1440, 900),
  ]) {
    for (final language in ['en', 'ru']) {
      for (final brightness in Brightness.values) {
        testWidgets(
          'Sheet, person, Request and Post slots mirror with 48 dp hit areas at ${size.width.toInt()} px $language ${brightness.name} 1.3x',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetDevicePixelRatio);
            addTearDown(tester.view.resetPhysicalSize);
            final locale = Locale(language);
            final errors = <String>[];
            for (final multiline in [false, true]) {
              Map<String, Rect>? original;
              for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
                await tester.pumpWidget(
                  MaterialApp(
                    theme: brightness == Brightness.dark
                        ? TenturaTheme.dark()
                        : TenturaTheme.light(),
                    locale: locale,
                    localizationsDelegates: L10n.localizationsDelegates,
                    supportedLocales: L10n.supportedLocales,
                    home: TenturaResponsiveScope(
                      child: Scaffold(
                        body: MediaQuery(
                          data: MediaQueryData(
                            size: size,
                            textScaler: const TextScaler.linear(1.3),
                          ),
                          child: Directionality(
                            textDirection: direction,
                            child: _content(locale, multiline),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
                expect(tester.takeException(), isNull);
                final differences = <String>[];
                final slots = await _measure(
                  tester,
                  size,
                  direction == TextDirection.rtl,
                  multiline,
                  differences,
                );
                if (original != null) {
                  for (final entry in original.entries) {
                    final ltr = entry.value;
                    final rtl = slots[entry.key]!;
                    expect(
                      rtl.left,
                      closeTo(size.width - ltr.right, .5),
                      reason: entry.key,
                    );
                    expect(rtl.top, closeTo(ltr.top, .5), reason: entry.key);
                    expect(
                      rtl.width,
                      closeTo(ltr.width, .01),
                      reason: entry.key,
                    );
                    expect(
                      rtl.height,
                      closeTo(ltr.height, .01),
                      reason: entry.key,
                    );
                  }
                }
                original = slots;
                if (differences.isNotEmpty) {
                  errors.add(
                    '${direction.name}, multiline=$multiline: ${differences.join('; ')}',
                  );
                }
              }
            }
            expect(errors, isEmpty);
          },
        );
      }
    }
  }

  for (final (:size, :scale) in [
    (size: const Size(320, 568), scale: 1.0),
    (size: const Size(375, 667), scale: 1.0),
    (size: const Size(375, 667), scale: 2.0),
    (size: const Size(667, 375), scale: 1.0),
    (size: const Size(667, 375), scale: 2.0),
  ]) {
    testWidgets(
      'B2 sheet keeps gutters and gaps at '
      '${size.width.toInt()}×${size.height.toInt()} text scale $scale',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(
          MaterialApp(
            theme: TenturaTheme.light(),
            locale: const Locale('en'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: TenturaResponsiveScope(
              child: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(
                    size: size,
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: _content(const Locale('en'), false),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        final differences = <String>[];
        await _measure(tester, size, false, false, differences);
        expect(differences, isEmpty);
      },
    );
  }
}
