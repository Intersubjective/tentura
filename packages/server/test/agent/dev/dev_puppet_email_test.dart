import 'package:test/test.dart';

import 'package:tentura_server/domain/port/dev_puppet_repository_port.dart';

void main() {
  test('puppet emails distinguish dashed key boundaries and are stable', () {
    final first = devPuppetEmail('run-a', 'b');
    final second = devPuppetEmail('run', 'a-b');
    expect(first, endsWith('@test.tentura.local'));
    expect(second, endsWith('@test.tentura.local'));
    expect(devPuppetEmail('run-a', 'b'), first);
    expect(devPuppetEmail('run', 'a-b'), second);
    expect(second, isNot(first));
  });
}
