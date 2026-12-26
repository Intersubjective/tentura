// The Post→Request invite step reuses the Forward picker through
// `ForwardTargetProfile.postBudInvite`: the profile getters switch the picker
// affordances on and off per use.

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/forward/domain/forward_target_profile.dart';

void main() {
  group('Inviting Post members to a budded Request', () {
    const p = ForwardTargetProfile.postBudInvite;

    test('hides lineage, attribution and the offer-help nudge', () {
      expect(p.showsLineage, isFalse);
      expect(p.showsAttribution, isFalse);
      expect(p.nudgesOfferHelp, isFalse);
    });

    test('keeps one personal note per invitee, written on the row', () {
      expect(p.showsPersonalNotes, isTrue);
      expect(p.showsNotesOnRows, isTrue);
    });
  });

  group('Forwarding a Request or a Post keeps its affordances', () {
    test('a Request shows every request-only affordance', () {
      const p = ForwardTargetProfile.request;
      expect(p.showsPersonalNotes, isTrue);
      expect(p.showsNotesOnRows, isFalse);
      expect(p.showsLineage, isTrue);
      expect(p.showsAttribution, isTrue);
      expect(p.nudgesOfferHelp, isTrue);
    });

    test('a Post shows none of the request-only affordances', () {
      const p = ForwardTargetProfile.post;
      expect(p.showsPersonalNotes, isFalse);
      expect(p.showsNotesOnRows, isFalse);
      expect(p.showsLineage, isFalse);
      expect(p.showsAttribution, isFalse);
      expect(p.nudgesOfferHelp, isFalse);
    });
  });
}
