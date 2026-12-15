import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/ui/util/plain_text_preview.dart';

void main() {
  const verbatim = 'if a<b and c>d then e; 2 <3 love; <i>keep</i>';

  group('postRootExcerptForPlainPreview', () {
    test('keeps angle brackets verbatim on nullable excerpt', () {
      expect(
        postRootExcerptForPlainPreview(verbatim),
        verbatim,
      );
      expect(postRootExcerptForPlainPreview(null), '');
      expect(postRootExcerptForPlainPreview('  '), '');
    });

    test('collapses whitespace on excerpt', () {
      expect(
        postRootExcerptForPlainPreview('hello\n\t  world'),
        'hello world',
      );
    });
  });

  group('collapseWhitespaceForPlainPreview', () {
    test('keeps comparisons, markup-like spans and unicode verbatim', () {
      expect(collapseWhitespaceForPlainPreview(verbatim), verbatim);
      expect(collapseWhitespaceForPlainPreview('a < b'), 'a < b');
      expect(collapseWhitespaceForPlainPreview('->'), '->');
      expect(collapseWhitespaceForPlainPreview('≤ 3'), '≤ 3');
      expect(
        collapseWhitespaceForPlainPreview('مرحبا plain 测试'),
        'مرحبا plain 测试',
      );
    });

    test('collapses internal whitespace and trims', () {
      expect(
        collapseWhitespaceForPlainPreview('  one   two\nthree  '),
        'one two three',
      );
    });

    test('preserves multiline angle text without merging lines into tags', () {
      expect(
        collapseWhitespaceForPlainPreview('a <b\nc> d'),
        'a <b c> d',
      );
    });
  });
}
