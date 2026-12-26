// #730: someone who dismissed the Request stays out of the Forward picker.
//
// #722: "Already in the chain N" must not count people the viewer cannot see
// as people (no trust, no rank toward them, no shared Request). The count and
// the list hold only people the viewer can see.

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/candidate_involvement.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/ui/bloc/forward_state.dart';
import 'package:tentura/features/forward/ui/model/forward_recipient_row_host.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';

const _dismissed = ForwardCandidate(
  profile: Profile(id: 'carol', displayName: 'Carol', rScore: 1, score: 40),
  involvement: CandidateInvolvement.declined,
);

void main() {
  group('#730 a dismissed row', () {
    // The person card, not the row, tells the author to use People > Invite.
    test('says so in a few words', () {
      expect(
        forwardRecipientChainStatus(L10nEn(), _dismissed)?.status,
        'Dismissed this request',
      );
      expect(
        forwardRecipientChainStatus(L10nRu(), _dismissed)?.status,
        'Убрал(а) этот запрос',
      );
    });

    test('the person stays blocked', () {
      expect(_dismissed.canForwardToOn(DateTime.utc(2026, 10, 25)), isFalse);
    });
  });

  group('#722 the chain counts only people the viewer can see', () {
    const seen = ForwardCandidate(
      profile: Profile(id: 'dave', displayName: 'Dave', rScore: 1, score: 30),
      involvement: CandidateInvolvement.forwarded,
    );
    const bonded = ForwardCandidate(
      profile: Profile(
        id: 'eve',
        displayName: 'Eve',
        sharesActiveContext: true,
      ),
      involvement: CandidateInvolvement.watching,
    );
    // Reaches the viewer, but the viewer neither trusts nor ranks them.
    const unseenByViewer = ForwardCandidate(
      profile: Profile(
        id: 'stranger',
        displayName: 'Stranger',
        rScore: 1,
        subjectExplicitlyTrustsViewer: true,
      ),
      involvement: CandidateInvolvement.forwarded,
    );

    ForwardState state({List<ForwardCandidate>? candidates}) => ForwardState(
      beaconId: 'B1',
      candidates: candidates ?? const [seen, bonded, unseenByViewer],
      showsChain: true,
    );

    test('the count leaves out people the viewer cannot see', () {
      expect(state().chainRecipients, hasLength(2));
    });

    test('the count matches the rows the chain lists', () {
      final s = state();
      expect(
        s.visibleRecipients.map((c) => c.id).toSet(),
        {'dave', 'eve'},
      );
      expect(s.visibleRecipients, hasLength(s.chainRecipients.length));
    });

    test('the full list leaves them out too', () {
      final s = state().copyWith(showsChain: false);
      expect(
        s.visibleRecipients.map((c) => c.id).toSet(),
        {'dave', 'eve'},
      );
    });

    test('a Post author still counts on a Post', () {
      const author = ForwardCandidate(
        profile: Profile(id: 'alice', displayName: 'Alice'),
        involvement: CandidateInvolvement.author,
      );
      final s = ForwardState(
        beaconId: 'P1',
        beacon: Beacon.empty.copyWith(id: 'P1', kind: BeaconKind.post),
        candidates: const [author, unseenByViewer],
        showsChain: true,
      );
      expect(s.chainRecipients, hasLength(1));
      expect(s.visibleRecipients.single.id, 'alice');
    });
  });
}
