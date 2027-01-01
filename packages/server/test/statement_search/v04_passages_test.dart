import 'package:test/test.dart';

import 'package:tentura_server/domain/policy/statement_passages.dart';

void main() {
  test('only extra passages, without duplicate or blank lines', () {
    expect(statementPassages('One short skill.\n'), isEmpty);
    expect(statementPassages('One\r\n\n  Two \nOne'), ['One', 'Two']);
  });
  test('long prose keeps whole sentences and the tail of unbroken text', () {
    final first = '${'слово ' * 45}мастер.';
    final last = '${'🚲' * 340}尾';
    expect(statementPassages('$first $last'), [
      first,
      '🚲' * 320,
      '${'🚲' * 20}尾',
    ]);
  });
  test('a list bounds inference work without dropping the last skills', () {
    final text = List.generate(75, (i) => 'skill $i').join('\n');
    final parts = statementPassages(text);
    expect(parts.length, lessThanOrEqualTo(16));
    expect(parts.join('\n'), text);
  });
}
