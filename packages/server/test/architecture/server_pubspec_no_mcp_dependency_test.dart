import 'dart:io';

import 'package:pubspec_parse/pubspec_parse.dart';
import 'package:test/test.dart';

void main() {
  test('the server has no production dependency on an MCP package', () {
    final pubspec = Pubspec.parse(File('pubspec.yaml').readAsStringSync());
    expect(pubspec.name, 'tentura_server');
    final mcp = RegExp('mcp', caseSensitive: false);
    expect(pubspec.dependencies.keys.where(mcp.hasMatch), isEmpty);
  });
}
