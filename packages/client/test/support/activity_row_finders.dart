import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/inbox/ui/widget/activity_row.dart';

/// The last line of an Activity row, «20h · [detail]», with exactly this
/// detail whatever the age.
Finder activityRowDetail(String detail) => find.byWidgetPredicate(
  (widget) =>
      widget is Text &&
      (widget.data?.endsWith(' · $detail') ?? false) &&
      !widget.data!
          .substring(0, widget.data!.length - ' · $detail'.length)
          .contains(' · '),
  description: 'an Activity row ending in "$detail"',
);

/// The last line of an Activity row that starts with [age], in the text
/// column, whatever detail follows it.
Finder activityRowAge(String age) => find.byWidgetPredicate(
  (widget) =>
      widget is Text &&
      widget.key == ActivityRowMeta.ageKey &&
      widget.data!.split(' · ').first == age,
  description: 'an Activity row aged "$age"',
);
