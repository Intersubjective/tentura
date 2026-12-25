import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/ui/util/plain_text_preview.dart';

/// Both preview entry points, applied to the same text.
void _expectPreview(String input, String expected) {
  expect(stripAngleBracketRegionsForPlainPreview(input), expected);
  expect(postRootExcerptForPlainPreview(input), expected);
}

void main() {
  group('plain preview shows typed tags verbatim', () {
    for (final input in [
      'a <b>bold</b> word',
      'x <script>alert(1)</script> y',
      'see <a href="u">link</a>',
      'one<br/>two',
      '<b></b>',
      'QA-FX 1109 <b>bold</b> and <script>alert(1)</script> test',
    ]) {
      test(input, () => _expectPreview(input, input));
    }
  });

  group('plain preview keeps angle text and entities as typed', () {
    for (final input in [
      'a<b and c>d',
      '2 <3',
      'x <> y',
      'a &lt;b&gt; c',
      'a < b',
      '->',
      '≤ 3',
      'مرحبا plain 测试',
    ]) {
      test(input, () => _expectPreview(input, input));
    }
  });

  group('plain preview shapes whitespace', () {
    test('collapses runs and trims the ends', () {
      _expectPreview('  hello   world  \n', 'hello world');
    });

    test('joins lines, including inside angle brackets', () {
      _expectPreview('a <b\nc> d', 'a <b c> d');
    });

    test('is empty for a missing or blank excerpt', () {
      expect(postRootExcerptForPlainPreview(null), '');
      _expectPreview('  ', '');
    });
  });
}
