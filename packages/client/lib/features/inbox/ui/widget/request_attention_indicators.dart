import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/request_attention_predicate.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// The number a Request card carries beside its menu iff the Request has live
/// obligations (D09, contract §6).
///
/// Its other indicator, a dot iff the Request has at least one uncleared
/// optional event or outcome, stands after the card's title
/// ([TenturaUnreadTitle] under [dotKey]). The two are **independent**: a
/// Request with both shows both. They ask [requestCount] / [requestHasDot] —
/// the same functions the surface indicator and the surface's default list ask
/// (M1), so a card cannot disagree with the tab above it.
class RequestAttentionIndicators extends StatelessWidget {
  const RequestAttentionIndicators({required this.facts, super.key});

  static const dotKey = ValueKey('request-attention-dot');
  static const countKey = ValueKey('request-attention-count');

  final RequestAttentionFacts facts;

  @override
  Widget build(BuildContext context) {
    final count = requestCount(facts);
    if (count <= 0) return const SizedBox.shrink();
    return Semantics(
      key: countKey,
      label: L10n.of(context)!.myWorkNavBadgeObligations(count),
      excludeSemantics: true,
      container: true,
      child: TenturaCountBadge.attention(count: count),
    );
  }
}
