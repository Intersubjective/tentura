@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

// A path-specific handle takes precedence over Caddy's unmatched app handle.
String? _handleBody(String source, String path) => RegExp(
  '^([ \\t]*)handle[ \\t]+${RegExp.escape(path)}[ \\t]*\\{[ \\t]*\$'
  r'([\s\S]*?)^\1\}[ \t]*$',
  multiLine: true,
).firstMatch(source)?[2];

void main() {
  for (final (url, file) in [
    ('/privacy', '/privacy.html'),
    ('/terms/ai-assistants', '/terms-ai.html'),
  ]) {
    test('$url serves the landing document without cross-origin isolation', () {
      final source = File('../../Caddyfile').readAsStringSync();
      final body = _handleBody(source, url);
      expect(body, isNotNull, reason: '$url must not hit the app catch-all');
      final directives = body!
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty && !line.startsWith('#'))
          .map((line) => line.split(RegExp(r'\s+')));
      expect(
        directives.where((tokens) => tokens.first == 'root').expand((t) => t),
        contains(r'{$LANDING_ROOT:/srv/landing}'),
      );
      expect(
        directives
            .where((tokens) => ['rewrite', 'try_files'].contains(tokens.first))
            .expand((tokens) => tokens.skip(1)),
        contains(file),
      );
      expect(directives.map((tokens) => tokens.first), contains('file_server'));
      final isolationHeader = RegExp(
        r'^Cross-Origin-(?:Opener|Embedder)-Policy$',
        caseSensitive: false,
      );
      expect(
        directives.expand((tokens) => tokens).where(isolationHeader.hasMatch),
        isEmpty,
      );
    });
  }
}
