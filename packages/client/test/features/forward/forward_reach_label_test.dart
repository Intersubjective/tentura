import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/domain/entity/forward_reach.dart';
import 'package:tentura/features/forward/ui/model/forward_recipient_row_host.dart';
import 'package:tentura/ui/l10n/l10n.dart';

void main() {
  final l10n = lookupL10n(const Locale('ru'));
  const first = Profile(contactName: 'Алиса', displayName: 'Alice');
  const second = Profile(contactName: '  ', displayName: 'Борис');
  for (final (description, count, profiles, expected) in [
    (
      'no vouchers means a distant connection',
      0,
      const <Profile>[],
      l10n.forwardReachDistantConnection,
    ),
    (
      'one voucher names the contact alias',
      1,
      [first],
      l10n.forwardReachVouchedByOne('Алиса'),
    ),
    (
      'two vouchers use the display name for a blank contact alias',
      2,
      [first, second],
      l10n.forwardReachVouchedByTwo('Алиса', 'Борис'),
    ),
    (
      'two vouchers with one known name show one other person',
      2,
      [first],
      l10n.forwardReachVouchedByOneAndOthers('Алиса', 1),
    ),
    (
      'four vouchers show the first name and three others',
      4,
      [first, second],
      l10n.forwardReachVouchedByOneAndOthers('Алиса', 3),
    ),
  ]) {
    test(description, () {
      final candidate = ForwardCandidate(
        profile: const Profile(),
        reach: ForwardReach(
          kind: ForwardReachKind.viaConnection,
          viaCount: count,
          via: profiles,
        ),
      );
      expect(forwardReachReasonLabel(l10n, candidate), expected);
    });
  }
}
