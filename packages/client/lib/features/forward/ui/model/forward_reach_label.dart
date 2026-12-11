import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/forward_candidate.dart';

String forwardReachVouchedLabel(L10n l10n, ForwardCandidate candidate) {
  final via = candidate.reachViaProfiles;
  final total = candidate.reachViaCount;
  if (via.isEmpty || total <= 0) {
    return l10n.forwardReachDistantConnection;
  }
  final first = via.first.shownNameOr(via.first.displayName);
  if (total == 1) {
    return l10n.forwardReachVouchedByOne(first);
  }
  if (total == 2 && via.length >= 2) {
    final second = via[1].shownNameOr(via[1].displayName);
    return l10n.forwardReachVouchedByTwo(first, second);
  }
  final others = total - 1;
  return l10n.forwardReachVouchedByOneAndOthers(first, others);
}
