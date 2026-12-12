import 'dart:io';

import 'package:http/http.dart' as http;

import 'checks.dart';
import 'probe.dart';

/// Requires a live MCP access token and an access token from a revoked grant.
/// Supply credentials through the environment instead of command-line flags.
/// Adding a narrower token enables the full suite. Its grant must omit a scope
/// needed by a listed read-only tool, identified by MCP_CONFORMANCE_MISSING_SCOPE
/// (default: people.write).
Future<void> main(List<String> args) async {
  final baseUrl = args.length == 2 && args.first == '--base-url'
      ? Uri.tryParse(args.last)
      : null;
  final liveToken = Platform.environment['MCP_CONFORMANCE_ACCESS_TOKEN'];
  final revokedToken =
      Platform.environment['MCP_CONFORMANCE_REVOKED_GRANT_TOKEN'];
  final limitedToken =
      Platform.environment['MCP_CONFORMANCE_LIMITED_ACCESS_TOKEN'];
  final missingScope =
      Platform.environment['MCP_CONFORMANCE_MISSING_SCOPE'] ?? 'people.write';
  if (baseUrl == null ||
      !const {'http', 'https'}.contains(baseUrl.scheme) ||
      !baseUrl.hasAuthority ||
      liveToken == null ||
      liveToken.isEmpty ||
      revokedToken == null ||
      revokedToken.isEmpty ||
      liveToken == revokedToken ||
      limitedToken != null &&
          (limitedToken.isEmpty ||
              limitedToken == liveToken ||
              limitedToken == revokedToken ||
              missingScope.isEmpty)) {
    stderr.writeln(
      'Usage: dart run tool/mcp_conformance/main.dart --base-url <url>\n'
      'Set MCP_CONFORMANCE_ACCESS_TOKEN and MCP_CONFORMANCE_REVOKED_GRANT_TOKEN.\n'
      'For full coverage also set MCP_CONFORMANCE_LIMITED_ACCESS_TOKEN.',
    );
    exitCode = 64;
    return;
  }

  final client = http.Client();
  final checks = conformanceChecks(
    McpProbe(client, baseUrl),
    liveToken: liveToken,
    revokedToken: revokedToken,
    limitedToken: limitedToken,
    missingScope: missingScope,
  );
  try {
    for (final MapEntry(key: name, value: check) in checks.entries) {
      try {
        await check().timeout(const Duration(seconds: 10));
        stdout.writeln('PASS $name');
      } on Object catch (error) {
        stderr.writeln('FAIL $name: $error');
        exitCode = 1;
      }
    }
  } finally {
    client.close();
  }
}
