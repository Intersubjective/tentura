@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

const _agentPaths = ['/mcp', '/oauth/*', '/.well-known/oauth-*'];

List<String> _tokens(String line) => line.trim().split(RegExp(r'\s+'));

Iterable<String> _block(String source, String directive) {
  final opening = RegExp(
    '^([ \\t]*)${RegExp.escape(directive)}[ \\t]*\\{[ \\t]*\$',
    multiLine: true,
  ).firstMatch(source);
  if (opening == null) return const [];
  final closing = RegExp(
    '^${opening[1]}\\}[ \\t]*\$',
    multiLine: true,
  ).firstMatch(source.substring(opening.end));
  if (closing == null) return const [];
  return source.substring(opening.end, opening.end + closing.start).split('\n');
}

Iterable<String> _pathsForMatcher(String source, String matcher) sync* {
  if (matcher.startsWith('/')) {
    yield matcher;
    return;
  }
  if (!matcher.startsWith('@')) return;

  for (final line in source.split('\n')) {
    final tokens = _tokens(line);
    if (tokens.length > 2 && tokens[0] == matcher && tokens[1] == 'path') {
      yield* tokens.skip(2);
    }
  }
  for (final line in _block(source, matcher)) {
    final tokens = _tokens(line);
    if (tokens.first == 'path') yield* tokens.skip(1);
  }
}

Set<String> _pathsProxiedTo(String source, String upstream) {
  final handles = RegExp(
    r'^[ \t]*handle[ \t]+(\S+)[ \t]*\{[ \t]*$',
    multiLine: true,
  );
  return {
    for (final handle in handles.allMatches(source))
      if (_block(source, 'handle ${handle[1]}')
          .map(_tokens)
          .any(
            (tokens) =>
                tokens.length >= 2 &&
                tokens[0] == 'reverse_proxy' &&
                tokens[1] == upstream,
          ))
        ..._pathsForMatcher(source, handle[1]!),
  };
}

void main() {
  for (final (name, upstream) in [
    ('Caddyfile', r'{$TENTURA_UPSTREAM:tentura:2080}'),
    ('Caddyfile.local', '127.0.0.1:2080'),
  ]) {
    test(
      '$name proxies agent requests to the Tentura server without stripping the path',
      () {
        final source = File('../../$name').readAsStringSync();
        expect(_pathsProxiedTo(source, upstream), containsAll(_agentPaths));
      },
    );
  }

  test('local Flutter proxy excludes agent paths', () {
    final source = File('../../Caddyfile.local').readAsStringSync();
    final excludedPaths = _block(source, '@use_flutter')
        .map(_tokens)
        .where(
          (tokens) =>
              tokens.length > 2 && tokens[0] == 'not' && tokens[1] == 'path',
        )
        .expand((tokens) => tokens.skip(2));
    expect(excludedPaths, containsAll(_agentPaths));
  });
}
