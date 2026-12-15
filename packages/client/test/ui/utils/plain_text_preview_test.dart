import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/ui/util/plain_text_preview.dart';

void main() {
  group('plain preview keeps literal angles and normalizes whitespace', () {
    test('only recognizable markup disappears from the preview', () {
      const pairs = {
        'a<b and c>d': 'a<b and c>d',
        '2 <3 love': '2 <3 love',
        'x <> y': 'x <> y',
        'before <b>bold</b> after': 'before bold after',
        'x <script>alert(1)</script> y': 'x alert(1) y',
        'see <a href="u">link</a>': 'see link',
        'one<br/>two': 'onetwo',
      };
      expect(
        pairs.map(
          (input, _) => MapEntry(
            input,
            stripAngleBracketRegionsForPlainPreview(input),
          ),
        ),
        pairs,
      );
    });

    test(
      'ordinary text collapses internal whitespace and drops trailing whitespace',
      () {
        expect(
          stripAngleBracketRegionsForPlainPreview('hello   world  \n'),
          'hello world',
        );
      },
    );

    test('a padded post excerpt is trimmed without losing comparisons', () {
      expect(
        postRootExcerptForPlainPreview('  a<b and c>d   '),
        'a<b and c>d',
      );
    });
  });

  group('postRootExcerptForPlainPreview', () {
    test('strips tags from nullable excerpt', () {
      expect(
        postRootExcerptForPlainPreview(
          'QA-FX 1109 <b>bold</b> and <script>alert(1)</script> test',
        ),
        'QA-FX 1109 bold and alert(1) test',
      );
      expect(postRootExcerptForPlainPreview(null), '');
      expect(postRootExcerptForPlainPreview('  '), '');
    });
  });

  group('stripAngleBracketRegionsForPlainPreview', () {
    test('removes pseudo-markup tags while keeping surrounding words', () {
      expect(
        stripAngleBracketRegionsForPlainPreview(
          r'before <b>bold</b> after',
        ),
        'before bold after',
      );
    });

    test('removes script-like angle regions (inner text stays plain)', () {
      expect(
        stripAngleBracketRegionsForPlainPreview(
          r'x <script>alert(1)</script> y',
        ),
        'x alert(1) y',
      );
    });

    test('preserves standalone < and > (comparisons, arrows)', () {
      expect(stripAngleBracketRegionsForPlainPreview('a < b'), 'a < b');
      expect(stripAngleBracketRegionsForPlainPreview('->'), '->');
      expect(stripAngleBracketRegionsForPlainPreview('≤ 3'), '≤ 3');
    });

    test('preserves unicode and ordinary text', () {
      expect(
        stripAngleBracketRegionsForPlainPreview('مرحبا plain 测试'),
        'مرحبا plain 测试',
      );
    });

    test('does not treat multiline angle junk as one tag', () {
      expect(
        stripAngleBracketRegionsForPlainPreview('a <b\nc> d'),
        'a <b c> d',
      );
    });
  });
}
