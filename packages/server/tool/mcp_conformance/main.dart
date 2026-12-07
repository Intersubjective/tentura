import 'dart:io';

import 'package:http/http.dart' as http;

import 'probe.dart';

/// Requires a live MCP access token and an access token from a revoked grant.
/// Supply credentials through the environment instead of command-line flags.
Future<void> main(List<String> args) async {
  final baseUrl = args.length == 2 && args.first == '--base-url'
      ? Uri.tryParse(args.last)
      : null;
  final liveToken = Platform.environment['MCP_CONFORMANCE_ACCESS_TOKEN'];
  final revokedToken =
      Platform.environment['MCP_CONFORMANCE_REVOKED_GRANT_TOKEN'];
  if (baseUrl == null ||
      !const {'http', 'https'}.contains(baseUrl.scheme) ||
      !baseUrl.hasAuthority ||
      liveToken == null ||
      liveToken.isEmpty ||
      revokedToken == null ||
      revokedToken.isEmpty ||
      liveToken == revokedToken) {
    stderr.writeln(
      'Usage: dart run tool/mcp_conformance/main.dart --base-url <url>\n'
      'Set MCP_CONFORMANCE_ACCESS_TOKEN and MCP_CONFORMANCE_REVOKED_GRANT_TOKEN.',
    );
    exitCode = 64;
    return;
  }

  final client = http.Client();
  final probe = McpProbe(client, baseUrl);
  final checks = <String, Future<void> Function()>{
    'Unauthenticated POST receives the resource challenge': () async =>
        probe.expectUnauthorized(await probe.post('ping')),
    'Revoked grant receives the resource challenge': () async =>
        probe.expectUnauthorized(await probe.post('ping', token: revokedToken)),
    'initialize negotiates 2025-11-25 without a session': () =>
        probe.initialize(liveToken),
    'server/discover accepts 2026-07-28': () => probe.discover(liveToken),
    'ping returns an empty result': () => probe.ping(liveToken),
  };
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
