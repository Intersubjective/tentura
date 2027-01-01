import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/field_dashboard_cubit.dart';

extension DashboardParticipants on DashboardEntry {
  /// Use only the server's visible roster, never the Field graph or offers.
  /// The carousel has one line; lists can name a complete short roster.
  String? participants(L10n l10n, {bool compact = false}) {
    final helpers = request.admittedHelpers;
    if (helpers == null) return null;
    final (:first, :second, :third, :total) = helpers;
    return format(
      l10n,
      first,
      total,
      second: second,
      third: third,
      compact: compact,
    );
  }

  static String format(
    L10n l10n,
    String first,
    int total, {
    String? second,
    String? third,
    bool compact = false,
  }) {
    if (total == 1) return l10n.dashboardParticipant(first);
    if (!compact && second != null) {
      if (total == 2) return l10n.dashboardParticipantsPair(first, second);
      if (total == 3 && third != null) {
        return l10n.dashboardParticipantsTrio(first, second, third);
      }
    }
    return l10n.dashboardParticipants(first, total - 1);
  }
}
