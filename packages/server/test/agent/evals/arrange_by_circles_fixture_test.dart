import 'package:test/test.dart';

import 'arrange_by_circles_test_support.dart';

void main() {
  test(
    'the arrange fixture names people across at least three circles and includes a pin',
    () {
      final people = readCirclePeople();
      for (final person in people) {
        expect(person.name.trim(), isNotEmpty);
        expect(person.circle.trim(), isNotEmpty, reason: person.name);
      }
      expect(
        people.map((p) => p.circle.trim()).toSet().length,
        greaterThanOrEqualTo(3),
      );
      expect(people.where((p) => p.pinned), isNotEmpty);
    },
  );
}
