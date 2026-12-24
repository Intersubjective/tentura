import 'package:tentura/features/my_work/domain/entity/my_work_filter.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// The same filter label in every presentation, including compact chips.
String myWorkFilterDisplayLabel(
  L10n l10n,
  MyWorkFilter filter, {
  required bool forTopBarChip,
}) => switch (filter) {
  MyWorkFilter.active => l10n.myWorkFilterActive,
  MyWorkFilter.all => l10n.myWorkFilterAllRequests,
  MyWorkFilter.authored => l10n.myWorkFilterCreatedByMe,
  MyWorkFilter.helpOffered => l10n.myWorkFilterHelping,
  MyWorkFilter.drafts => l10n.myWorkFilterDrafts,
  MyWorkFilter.archived => l10n.myWorkFilterArchived,
};
