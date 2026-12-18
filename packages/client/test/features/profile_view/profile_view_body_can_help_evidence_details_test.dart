@TestOn('vm')
@Tags(['repo-files'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/phone_surface.dart';
import '../../support/profile_help_evidence_copy.dart';
import '../../support/profile_help_evidence_style.dart';
import '../../support/profile_help_evidence_wire.dart';
import '../../support/profile_screen_harness.dart';

final _visibleOutcome = evidenceEvent(
  kind: 'outcome_confirmation',
  day: 16,
  actor: confirmer,
  request: airportRequest,
);
final _hiddenActor = evidenceEvent(
  kind: 'outcome_confirmation',
  day: 15,
  request: (id: 'request-dog', title: 'Dog walking'),
);
final _hiddenRequest = evidenceEvent(
  kind: 'outcome_confirmation',
  day: 14,
  actor: forwarder,
  canReadRequest: false,
);
const _ru = Locale('ru');

void main() {
  testWidgets('a hidden actor has no avatar or profile action', (tester) async {
    await withProfileEvidenceWire(
      tester,
      pages: {
        '': evidencePage([_hiddenActor]),
      },
      exercise: (sent, navigator) async {
        final before = sent.length;
        await openEvidenceDetails(tester);
        final anonymous = _hiddenActorName;
        final confirmation = evidenceText('confirmed after Dog walking');
        evidenceRow(anonymous, '15 Dec 2026');
        expect(confirmation, findsOneWidget);
        final route = ModalRoute.of(tester.element(anonymous));
        expect(route, isNotNull);
        expect(
          find.byElementPredicate(
            (element) =>
                element.widget is TenturaAvatar &&
                ModalRoute.of(element) == route,
          ),
          findsNothing,
        );
        await tapEvidenceControl(tester, anonymous);
        await tapEvidenceControl(tester, confirmation);
        expect(navigator.named('openProfile'), isEmpty);
        expect(
          sent.skip(before).map((r) => r.operationName),
          isNot(contains(anyOf('UserFetchById', 'UsersFetchByIds'))),
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  testWidgets('a hidden Request uses neutral wording in its own event', (
    tester,
  ) async {
    await withProfileEvidenceWire(
      tester,
      pages: {
        '': evidencePage([_visibleOutcome, _hiddenRequest]),
      },
      exercise: (_, _) async {
        await openEvidenceDetails(tester);
        final visible = evidenceText('confirmed after Airport pickup');
        final hidden = evidenceText('confirmed after a Request you cannot see');
        expect(visible, findsOneWidget);
        final row = evidenceRow(hidden, '14 Dec 2026', separateFrom: visible);
        for (final privateCopy in [airportRequest.title, airportRequest.id]) {
          expect(
            find.descendant(
              of: row,
              matching: evidenceText(privateCopy),
              matchRoot: true,
            ),
            findsNothing,
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  });

  for (final tapAvatar in [false, true]) {
    testWidgets(
      'tapping an actor’s ${tapAvatar ? 'avatar' : 'name'} opens that actor’s profile',
      (tester) async {
        await withProfileEvidenceWire(
          tester,
          pages: {
            '': evidencePage([_visibleOutcome, _hiddenRequest]),
          },
          exercise: (_, navigator) async {
            await openEvidenceDetails(tester);
            expect(navigator.named('openProfile'), isEmpty);
            await tapEvidenceControl(
              tester,
              tapAvatar
                  ? actorAvatar(forwarder)
                  : evidenceText(forwarder.displayName),
            );
            expect(navigator.named('openProfile'), [
              NavIntent('openProfile', {'id': forwarder.id}),
            ]);
            expect(tester.takeException(), isNull);
          },
        );
      },
    );
  }

  for (final locale in [const Locale('en'), _ru]) {
    testWidgets(
      'an empty evidence list explains that there are no events in ${locale.languageCode}',
      (tester) async {
        await withProfileEvidenceWire(
          tester,
          locale: locale,
          pages: {'': evidencePage([])},
          exercise: (_, _) async {
            if (locale == _ru) {
              await openEvidenceDetails(tester, action: _russianDetails());
              expect(_translated(EvidenceCopy.empty), findsOneWidget);
              expect(
                find.textContaining(noEvidenceCopy, findRichText: true),
                findsNothing,
              );
              expect(_translated(EvidenceCopy.loadMore), findsNothing);
            } else {
              await openEvidenceDetails(tester);
              expect(
                find.textContaining(noEvidenceCopy, findRichText: true),
                findsOneWidget,
              );
            }
            expect(
              find.textContaining(
                RegExp(r'\b\d{1,2}(?: [A-Z][a-z]{2} |\.\d{2}\.)\d{4}\b'),
                findRichText: true,
              ),
              findsNothing,
              reason:
                  'Every evidence row is dated; none belong in an empty list',
            );
            for (final english in [
              'confirmed after ',
              'forwarded you to them for ',
              'picked by people in your network',
              'Load more',
            ]) {
              expect(evidenceText(english), findsNothing);
            }
            expect(tester.takeException(), isNull);
          },
        );
      },
    );
  }

  for (final size in [const Size(375, 812), const Size(1440, 900)]) {
    testWidgets(
      'mixed-visibility evidence fits at ${size.width.toInt()}×${size.height.toInt()}',
      (tester) async {
        useProfileViewport(tester, size);
        await withProfileEvidenceWire(
          tester,
          pages: {
            '': evidencePage([_visibleOutcome, _hiddenActor, _hiddenRequest]),
          },
          exercise: (_, _) async {
            expect(
              rawEvidenceStyles(),
              isEmpty,
              reason: 'Use design-system tokens',
            );
            await openEvidenceDetails(tester);
            for (final label in [
              evidenceText('confirmed after Airport pickup'),
              _hiddenActorName,
              evidenceText('a Request you cannot see'),
            ]) {
              await _expectInViewport(tester, label);
            }
            expect(find.text('Load more', findRichText: true), findsNothing);
          },
        );
      },
    );
  }

  testWidgets(
    'the narrow phone shows Russian evidence, dates and pagination without English fallbacks',
    (tester) async {
      await usePhoneSurface(tester);
      await withProfileEvidenceWire(
        tester,
        locale: _ru,
        pages: {
          '': evidencePage([
            _visibleOutcome,
            evidenceEvent(kind: 'forward', day: 15, actor: forwarder),
          ], nextCursor: 'c1'),
          'c1': evidencePage([
            evidenceEvent(kind: 'seed', day: 14),
            evidenceEvent(
              kind: 'outcome_confirmation',
              day: 13,
              canReadRequest: false,
            ),
          ]),
        },
        exercise: (_, _) async {
          await openEvidenceDetails(tester, action: _russianDetails());
          final l10n = lookupL10n(_ru);
          final outcome = _translated(EvidenceCopy.outcome);
          final forward = _translated(
            EvidenceCopy.forward,
            value: CapabilityTag.transport.labelOf(l10n),
          );
          await _expectInViewport(tester, outcome);
          await _expectInViewport(tester, forward);
          evidenceRow(outcome, '16.12.2026', separateFrom: forward);
          evidenceRow(forward, '15.12.2026', separateFrom: outcome);
          await tapEvidenceControl(tester, _translated(EvidenceCopy.loadMore));
          for (final copy in [
            EvidenceCopy.seed,
            EvidenceCopy.hiddenActor,
            EvidenceCopy.hiddenRequest,
          ]) {
            // A seed with no visible picker may also use the neutral name.
            final label = _translated(copy);
            await _expectInViewport(
              tester,
              copy == EvidenceCopy.hiddenActor ? label.last : label,
            );
          }
          final seed = _translated(EvidenceCopy.seed);
          final hiddenRequest = _translated(EvidenceCopy.hiddenRequest);
          evidenceRow(seed, '14.12.2026', separateFrom: hiddenRequest);
          evidenceRow(hiddenRequest, '13.12.2026', separateFrom: seed);
          for (final copy in EvidenceCopy.values) {
            if (copy == EvidenceCopy.empty) continue;
            expect(
              evidenceText(copy.render(copy.english)),
              findsNothing,
            );
          }
          expect(_translated(EvidenceCopy.loadMore), findsNothing);
        },
      );
    },
  );
}

// The tier explanation itself contains the same phrase in a longer sentence.
final _hiddenActorName = find.textContaining(
  RegExp(r'^someone in your network$', caseSensitive: false),
  findRichText: true,
);

// Read the actual paired catalog messages instead of pinning one possible
// Russian translation or importing localization getters that do not yet exist.
Finder _translated(EvidenceCopy copy, {String? value, String? fallback}) {
  final en = readEvidenceArb('en');
  final ru = readEvidenceArb('ru');
  final messages = {
    for (final entry in copy.entries(en))
      if (ru[entry.key] case final String text when text.trim().isNotEmpty)
        copy.render(text, value: value),
  };
  if (messages.isEmpty && fallback != null) messages.add(fallback);
  return find.textContaining(
    messages.isEmpty
        ? RegExp('(?!)')
        : RegExp(messages.map(RegExp.escape).join('|'), caseSensitive: false),
    findRichText: true,
  );
}

Finder _russianDetails() =>
    _translated(EvidenceCopy.details, fallback: 'Подробнее');

Future<void> _expectInViewport(WidgetTester tester, Finder text) async {
  expect(text, findsOneWidget);
  await tester.ensureVisible(text);
  await tester.pumpAndSettle();
  expect(text.hitTestable(), findsOneWidget);
  expect(tester.takeException(), isNull);
}
