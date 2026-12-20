import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/constellation/domain/recipient_intent.dart';

void main() {
  const all = {'A', 'B', 'C'};
  const ab = ['A', 'B'];
  const bc = ['B', 'C'];
  const ac = ['A', 'C'];

  test('each tag withdraws only its own contribution', () {
    final both = RecipientIntent(
      all,
    ).addByTag('first', ab).addByTag('second', bc);
    expect(both.selected, all);
    final second = both.removeByTag('first');
    expect(second.selected, {'B', 'C'});
    expect(second.removeByTag('second').selected, isEmpty);
    expect(both.selected, all);
  });

  test('removing the only tag leaves a manual pick intact', () {
    final tagged = RecipientIntent(const {
      'A',
      'B',
    }).addManually('A').addByTag('t', ab);
    expect(tagged.selected, {'A', 'B'});
    expect(tagged.removeByTag('t').selected, {'A'});
  });

  test(
    'only a manual re-add clears an exclusion across tags and eligibility changes',
    () {
      final first = RecipientIntent(const {'A', 'B'}).addByTag('first', ab);
      expect(first.selected, {'A', 'B'});
      final excluded = first.toggle('A');
      expect(excluded.selected, {'B'});
      final second = excluded.withEligible(all).addByTag('second', ac);
      expect(second.selected, {'B', 'C'});
      final refreshed = second.withEligible({'B', 'C'}).withEligible(all);
      expect(refreshed.selected, {'B', 'C'});
      final restored = refreshed.addManually('A');
      expect(restored.selected, all);
      expect(restored.removeByTag('first').removeByTag('second').selected, {
        'A',
      });
    },
  );

  test(
    'a picked tag freezes eligible members but still loses ineligible people',
    () {
      final first = RecipientIntent(const {'A'}).addByTag('first', ab);
      expect(first.selected, {'A'});
      final wider = first.withEligible({'A', 'B'});
      expect(wider.selected, {'A'});
      expect(wider.withEligible({'B'}).selected, isEmpty);
    },
  );

  test('ineligible and unknown people are never selected', () {
    final intent = RecipientIntent(const {
      'A',
    }).addManually('B').toggle('unknown');
    expect(intent.selected, isEmpty);
  });

  test('a second manual toggle excludes the person from later tags', () {
    final intent = RecipientIntent(all).toggle('A').toggle('A');
    expect(intent.selected, isEmpty);
    expect(intent.addByTag('first', ab).selected, {'B'});
  });

  test('collections are defensively copied and immutable', () {
    final eligible = {'A', 'B'};
    final members = {'A'};
    final model = RecipientIntent(
      eligible,
    ).addByTag('first', members).addManually('B');
    eligible.clear();
    members.clear();
    expect(model.selected, {'A', 'B'});
    expect(model.eligible.clear, throwsUnsupportedError);
    expect(model.manualAdded.clear, throwsUnsupportedError);
    expect(model.manualRemoved.clear, throwsUnsupportedError);
    expect(model.tagMembers.clear, throwsUnsupportedError);
    expect(model.tagMembers['first']?.clear, throwsUnsupportedError);
    expect(model.selected.clear, throwsUnsupportedError);
  });
}
