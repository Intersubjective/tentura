import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/domain/recipient_intent.dart';

void main() {
  const eligible = {'near', 'middle', 'far', 'fourth', 'fifth'};

  RecipientIntent selection({Set<String>? eligibleIds}) => RecipientIntent(
    eligibleIds ?? eligible,
  ).addManually('near').addManually('middle');

  group('adding a tag', () {
    test('selects the tag members not already picked', () {
      final updated = selection().addByTag('t1', ['far', 'fourth']);

      expect(updated.selected, {'near', 'middle', 'far', 'fourth'});
    });

    test('leaves the original selection untouched', () {
      final original = selection()..addByTag('t1', ['far']);

      expect(original.selected, {'near', 'middle'});
    });

    test('selects members who have no position', () {
      final model = selection(
        eligibleIds: {...eligible, 'unplaced'},
      ).addByTag('t1', ['unplaced']);

      expect(model.selected, {'near', 'middle', 'unplaced'});
    });

    test('ignores members who are not eligible', () {
      final model = selection(
        eligibleIds: {'near', 'middle', 'far'},
      ).addByTag('t1', ['far', 'fourth', 'stranger']);

      expect(model.selected, {'near', 'middle', 'far'});
    });

    test('keeps a tag member the viewer removed by hand excluded', () {
      final model = selection().toggle('near').addByTag('t1', ['near', 'far']);

      expect(model.selected, {'middle', 'far'});
    });
  });

  group('removing a tag', () {
    test('takes back the people it added not already picked', () {
      final model = selection()
          .addByTag('t1', ['far', 'fourth'])
          .removeByTag('t1');

      expect(model.selected, {'near', 'middle'});
    });

    test('keeps tag members who are already selected', () {
      final model = selection()
          .addByTag('t1', ['near', 'far'])
          .removeByTag('t1');

      expect(model.selected, {'near', 'middle'});
    });

    test('keeps tag members who were added individually before the tag', () {
      final model = selection()
          .toggle('far')
          .addByTag('t1', ['far', 'fourth'])
          .removeByTag('t1');

      expect(model.selected, {'near', 'middle', 'far'});
    });

    test('keeps tag members who were added individually after the tag', () {
      final model = selection()
          .addByTag('t1', ['far', 'fourth'])
          .addManually('far')
          .removeByTag('t1');

      expect(model.selected, {'near', 'middle', 'far'});
    });

    test('keeps people another active tag also picked', () {
      final model = selection()
          .addByTag('t1', ['far', 'fourth'])
          .addByTag('t2', ['fourth', 'fifth'])
          .removeByTag('t1');

      expect(model.selected, {'near', 'middle', 'fourth', 'fifth'});
      expect(model.removeByTag('t2').selected, {'near', 'middle'});
    });

    test('an inactive tag changes nothing', () {
      final original = selection().toggle('far');

      expect(original.removeByTag('never-added').selected, original.selected);
    });

    test('adding the same tag twice and removing it once leaves no trace', () {
      final model = selection()
          .addByTag('t1', ['far'])
          .addByTag('t1', ['far'])
          .removeByTag('t1');

      expect(model.selected, {'near', 'middle'});
    });
  });

  test('manual additions and exclusions combine with tag picks', () {
    final model = selection()
        .toggle('middle') // removed by hand
        .toggle('far') // added by hand
        .addByTag('t1', ['fourth', 'middle'])
        .addByTag('t2', ['fifth']);

    expect(model.selected, {'near', 'far', 'fourth', 'fifth'});

    final withoutT1 = model.removeByTag('t1');
    expect(withoutT1.selected, {'near', 'far', 'fifth'});
    expect(withoutT1.removeByTag('t2').selected, {'near', 'far'});
  });

  test('the selection stays immutable', () {
    final model = selection().addByTag('t1', ['far']);

    expect(() => model.selected.clear(), throwsUnsupportedError);
  });
}
