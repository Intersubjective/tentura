import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/my_work/domain/entity/my_work_filter.dart';

void main() {
  test('Requests primary filters retain their chip reading order', () {
    expect(
      kMyWorkPrimaryFilters,
      [
        MyWorkFilter.active,
        MyWorkFilter.helpOffered,
        MyWorkFilter.drafts,
        MyWorkFilter.archived,
      ],
    );
  });
}
