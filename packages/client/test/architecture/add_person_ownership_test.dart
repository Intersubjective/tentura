@TestOn('vm')
@Tags(['add-person-lifecycle'])
library;

import 'package:flutter_test/flutter_test.dart';

import '../support/add_person_ownership.dart';

void main() {
  test(
    'One add-person sheet and one creation case own both steps',
    expectAddPersonOwnership,
  );
}
