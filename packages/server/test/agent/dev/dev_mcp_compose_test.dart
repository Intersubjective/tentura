@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';
// Use the same YAML parser as the deployment configuration checks.
// ignore: depend_on_referenced_packages
import 'package:yaml/yaml.dart';

void main() {
  test('Compose forwards both developer MCP settings to the server', () {
    final compose =
        loadYaml(File('../../compose.prod.yaml').readAsStringSync()) as YamlMap;
    final services = compose['services'] as YamlMap;
    final server = services['tentura'] as YamlMap;
    final environment = server['environment'];
    for (final name in ['DEV_MCP_ENABLED', 'DEV_MCP_TOKEN']) {
      final substitution = '\${$name}';
      if (environment is YamlMap) {
        expect(environment, contains(name));
        expect(environment[name], anyOf(isNull, substitution));
      } else {
        expect(environment, isA<YamlList>());
        expect(
          environment,
          anyOf(contains(name), contains('$name=$substitution')),
        );
      }
    }
  });
}
