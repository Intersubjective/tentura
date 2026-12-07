@Tags(['pg'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

Future<http.Response> _postCurrent(
  McpProbe probe, {
  required String token,
  required String method,
  required String methodHeader,
  String? nameHeader,
  Map<String, Object?>? params,
}) => probe.client.post(
  probe.baseUrl.resolve('/mcp'),
  headers: {
    'authorization': 'Bearer $token',
    'content-type': 'application/json',
    'accept': 'application/json, text/event-stream',
    'mcp-protocol-version': '2026-07-28',
    'mcp-method': methodHeader,
    'mcp-name': ?nameHeader,
  },
  body: jsonEncode({
    'jsonrpc': '2.0',
    'id': 'mcp-probe',
    'method': method,
    'params': ?params,
  }),
);

Future<void> main() {
  final tool = McpTestTool('test_tool');
  return McpPgFixture.register(
    'headers',
    (fixture) {
      test(
        'rejects a method header that differs from the JSON-RPC method',
        () async {
          final harness = fixture();
          final response = await _postCurrent(
            harness.probe,
            token: (await harness.issue()).access,
            method: 'tools/list',
            methodHeader: 'tools/call',
          );
          expectMcpError(response, -32020, statusCode: 400);
        },
      );

      test(
        'rejects a tool name header mismatch before invoking the tool',
        () async {
          final harness = fixture();
          final response = await _postCurrent(
            harness.probe,
            token: (await harness.issue()).access,
            method: 'tools/call',
            methodHeader: 'tools/call',
            nameHeader: 'other_tool',
            params: {'name': tool.name, 'arguments': <String, Object?>{}},
          );
          expect(tool.invocations, 0);
          expectMcpError(response, -32020, statusCode: 400);
        },
      );

      test(
        'rejects an unsupported revision and initializes without a revision header',
        () async {
          final harness = fixture();
          final token = (await harness.issue()).access;
          final initialize = await harness.probe.sendInitialize(token);
          expect(requireResult(initialize)['protocolVersion'], '2025-11-25');

          final unsupported = await harness.probe.post(
            'ping',
            token: token,
            revision: '2024-01-01',
          );
          expect(unsupported.statusCode, 400, reason: unsupported.body);
          requireNoRpcResult(unsupported);
        },
      );
    },
    requestContext: mcpRegistryContext(tools: [tool]),
  );
}
