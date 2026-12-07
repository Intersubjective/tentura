import 'dart:io';

import 'package:test/test.dart';

Iterable<File> _dartFiles(Directory directory) sync* {
  if (!directory.existsSync()) return;
  yield* directory
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('.dart'));
}

void main() {
  test(
    'HTTP adapters outside MCP and domain use cases do not import the MCP adapter',
    () {
      final lib = Directory('lib').absolute.uri;
      final mcpDirectory = lib.resolve('api/controllers/mcp/');
      final imports = RegExp(r'^\s*import\s+[^;]+;', multiLine: true);
      final targets = RegExp("""['"]([^'"]+)['"]""");
      const packagePrefix = 'package:tentura_server/';

      final files = [
        // Scan sibling adapters and all use cases so a differently named OAuth
        // controller or validator still has to respect the dependency boundary.
        // The root router is the composition point for both adapters.
        ..._dartFiles(Directory('lib/api')).where(
          (file) =>
              file.absolute.uri != lib.resolve('api/root_router.dart') &&
              !file.absolute.uri.toString().startsWith(mcpDirectory.toString()),
        ),
        ..._dartFiles(Directory('lib/domain/use_case')),
      ];

      final violations = <String>[];
      for (final file in files) {
        for (final directive in imports.allMatches(file.readAsStringSync())) {
          for (final literal in targets.allMatches(directive[0]!)) {
            final target = literal[1]!;
            final resolved = target.startsWith(packagePrefix)
                ? lib.resolve(target.substring(packagePrefix.length))
                : file.absolute.uri.resolve(target);
            if (resolved.toString().startsWith(mcpDirectory.toString())) {
              violations.add('${file.path} imports $target');
            }
          }
        }
      }
      expect(violations, isEmpty);
    },
  );
}
