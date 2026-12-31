@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/typography_expectations.dart';
import 'fixtures/constellation_reference_fixture.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Иван');
const _authorId = 'Uauthor000001';
const _postId = 'Ppost00000001';
const _excerpt = 'Собрание во дворе';
const _localeRu = Locale('ru');
const _localeEn = Locale('en');
const _desktop = Size(1440, 900);
const _pinRu = 'Закрепить';
const _unpinRu = 'Открепить';
const _hideRu = 'Скрыть с «Поля»';
final _panel = find.byKey(const Key('constellation.post_preview'));

const _phoneLabelMatrix = <(Size, double)>[
  (kPhoneSurface, 1.3),
  (kPhoneSurface, 2.0),
  (kNarrowPhoneSurface, 1.3),
  (kNarrowPhoneSurface, 2.0),
];

void main() {
  setUpAll(loadBundledBodyFont);

  testWidgets('Russian Post actions keep whole words from phone to desktop', (
    tester,
  ) async {
    final pin = _action(TestIds.constellationPinTarget);
    final hide = _action(TestIds.constellationHideFromField);

    for (final (size, scale) in _phoneLabelMatrix) {
      await _selectPost(tester, size: size, scale: scale);
      for (final (action, copy) in [(pin, _pinRu), (hide, _hideRu)]) {
        await tester.ensureVisible(action);
        await tester.pumpAndSettle();
        _expectLabel(tester, copy, action: action);
        expect(tester.takeException(), isNull);
      }
    }

    await _selectPost(tester, size: kPhoneSurface);
    for (final (action, copy) in [(pin, _pinRu), (hide, _hideRu)]) {
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      _expectLabel(tester, copy, action: action);
      expect(tester.takeException(), isNull);
    }

    await _selectPost(tester, size: _desktop);
    _expectLabel(tester, lookupL10n(_localeRu).constellationOpenPost);
    _expectLabel(tester, _hideRu, action: hide);
    _expectLabel(tester, _pinRu, action: pin);
  });

  testWidgets('English Post actions keep whole words on a phone at large text', (
    tester,
  ) async {
    final l10n = lookupL10n(_localeEn);
    final pin = _action(TestIds.constellationPinTarget);
    final hide = _action(TestIds.constellationHideFromField);

    for (final (size, scale) in _phoneLabelMatrix) {
      await _selectPost(
        tester,
        size: size,
        scale: scale,
        locale: _localeEn,
      );
      for (final (action, copy) in [
        (pin, l10n.constellationPinTarget),
        (hide, l10n.constellationHideFromField),
      ]) {
        await tester.ensureVisible(action);
        await tester.pumpAndSettle();
        _expectLabel(tester, copy, action: action);
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('A pinned Post shows the whole Russian Unpin label on desktop', (
    tester,
  ) async {
    await _selectPost(tester, size: _desktop, pinned: true);
    _expectLabel(
      tester,
      _unpinRu,
      action: _action(TestIds.constellationUnpinTarget),
    );
  });

  testWidgets('A hidden Post picked from search shows whole Russian actions', (
    tester,
  ) async {
    await _selectPost(tester, size: _desktop, hidden: true);
    expect(
      _action(TestIds.constellationHideFromField),
      findsNothing,
    );
    final showAgain = _action(TestIds.constellationShowAgain);
    _expectLabel(
      tester,
      _pinRu,
      action: _action(TestIds.constellationPinTarget),
    );
    _expectLabel(tester, 'Показать снова', action: showAgain);
    expect(showAgain.hitTestable(), findsOneWidget);
  });
}

Future<void> _selectPost(
  WidgetTester tester, {
  required Size size,
  bool pinned = false,
  bool hidden = false,
  double scale = 1,
  Locale locale = _localeRu,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  final sent = <WireSent>[];
  late ConstellationCubit cubit;
  await tester.runAsync(
    () => withRemoteWire(
      {'ConstellationFieldFetch': _field(pinned, hidden: hidden)},
      sent,
      (
        remote,
      ) async {
        final store = ConstellationStoreFixture(
          ConstellationRepository(remote),
          accountId: _viewer.id,
        );
        cubit = store.createCubit(viewer: _viewer);
        addTearDown(cubit.close);
        await store.ready();
        await cubit.load().timeout(const Duration(seconds: 15));
      },
    ),
  );
  expect(
    sent.map((request) => request.operationName),
    contains('ConstellationFieldFetch'),
  );
  await pumpConstellationBody(
    tester,
    cubit,
    size: size,
    textScale: scale,
    locale: locale,
    disableAnimations: true,
  );
  if (hidden) {
    cubit.fieldSearch.pick(
      row: 'constellation.field_search.post.$_postId',
      id: _postId,
      select: () => cubit.focusFieldSearchBeacon(
        beaconId: _postId,
        authorId: _authorId,
        insets: EdgeInsets.zero,
        hidden: true,
        title: _excerpt,
        isPost: true,
      ),
    );
  } else {
    final node = find
        .byKey(TestIds.key(TestIds.graphNode(_postId)))
        .hitTestable();
    expect(node, findsOneWidget);
    await tester.tap(node);
  }
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  expect(_panel, findsOneWidget);
  expect(_inPanel(find.text(_excerpt)), findsOneWidget);
  final context = tester.element(_panel);
  expect(MediaQuery.sizeOf(context), size);
  expect(Localizations.localeOf(context), locale);
  expect(MediaQuery.textScalerOf(context).scale(10), 10 * scale);
}

Finder _inPanel(Finder finder) => find.descendant(of: _panel, matching: finder);

Finder _action(String id) => _inPanel(find.byKey(TestIds.key(id)));

void _expectLabel(WidgetTester tester, String copy, {Finder? action}) {
  // Measure the painted paragraph rather than just the source string.
  final richLabel = find.descendant(
    of: action ?? _panel,
    matching: find.byWidgetPredicate(
      (widget) => widget is RichText && widget.text.toPlainText() == copy,
      description: 'painted label "$copy"',
    ),
  );
  expect(richLabel, findsOneWidget);
  final button =
      action ??
      find.ancestor(
        of: richLabel,
        matching: _inPanel(
          find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
        ),
      );
  expect(button, findsOneWidget);
  _expectInside(
    tester.getRect(button),
    tester.getRect(_panel),
    'Button "$copy" must fit in the Post panel',
  );

  final paragraph = tester.renderObject<RenderParagraph>(richLabel);
  expect(paragraph.didExceedMaxLines, isFalse, reason: '"$copy" is truncated');
  // A line break at a space may move the next word. A break within a word
  // produces selection boxes for that word on more than one line.
  for (final match in RegExp('[^ ]+').allMatches(copy)) {
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: match.start, extentOffset: match.end),
    );
    final word = match.group(0)!;
    expect(
      boxes.map((box) => box.top).toSet(),
      hasLength(1),
      reason: '"$word" in "$copy" must be painted on one line',
    );
    for (final box in boxes) {
      _expectUnclipped(paragraph, box.toRect(), word);
    }
  }
}

void _expectUnclipped(RenderParagraph paragraph, Rect glyphs, String word) {
  _expectInside(
    glyphs,
    Offset.zero & paragraph.size,
    '"$word" must fit its label',
  );
  RenderObject child = paragraph;
  while (child.parent != null) {
    final parent = child.parent!;
    if (parent.describeApproximatePaintClip(child) case final clip?) {
      _expectInside(
        MatrixUtils.transformRect(paragraph.getTransformTo(parent), glyphs),
        clip,
        '"$word" must not be clipped by ${parent.runtimeType}',
      );
    }
    child = parent;
  }
}

void _expectInside(Rect content, Rect container, String reason) {
  // Allow floating-point layout noise, but not a clipped logical pixel.
  expect(container.inflate(0.01).intersect(content), content, reason: reason);
}

Map<String, dynamic> _field(bool pinned, {required bool hidden}) {
  final now = DateTime.now().toUtc();
  final wire = constellationFieldWire(
    now: now,
    viewerId: _viewer.id,
    phantoms: [],
    contacts: const {_authorId: 'Анна Волкова'},
    anchors: [
      if (pinned)
        {
          'targetKind': 'BEACON',
          'targetId': _postId,
          'xUnits': 1.0,
          'yUnits': -1.0,
          'coordinateSpaceVersion': 1,
          'revision': '1',
          'placedAt': now.toIso8601String(),
        },
    ],
  );
  final field = wire['constellationField'] as Map<String, dynamic>;
  field['posts'] = [
    if (!hidden)
      {
        '__typename': 'v2_ConstellationPost',
        'id': _postId,
        'authorId': _authorId,
        'lastActivityAt': now.toIso8601String(),
        'expiresAt': null,
        'status': 0,
        'rootExcerpt': _excerpt,
        'isPinned': pinned,
        'hiddenReachCount': 0,
        'has_unread': false,
      },
  ];
  return wire;
}
