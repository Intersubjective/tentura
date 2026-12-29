import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';

McpProbe createMcpProbe(
  Handler handler,
  Uri origin, {
  required Map<String, Object> requestContext,
  bool closeAfterTest = true,
}) {
  final client = MockClient((request) async {
    final response = await handler(
      Request(
        request.method,
        request.url,
        headers: request.headers,
        body: request.bodyBytes,
        context: requestContext,
      ),
    );
    return http.Response.bytes(
      await response.read().expand((chunk) => chunk).toList(),
      response.statusCode,
      headers: response.headers,
    );
  });
  if (closeAfterTest) addTearDown(client.close);
  return McpProbe(client, origin);
}

/// Supplies registry entries through server-side Shelf context. The HTTP
/// requests contain only the normal JSON-RPC fields and headers.
Map<String, Object> mcpRegistryContext({
  Iterable<McpTestTool> tools = const [],
  List<({String uri, String name, String mimeType, String text})> resources =
      const [],
  List<({String name, String title, String text})> prompts = const [],
}) => {
  'tentura.test.mcpTools': {for (final tool in tools) tool.name: tool.entry},
  'tentura.test.mcpResources': {
    for (final resource in resources) resource.uri: resource,
  },
  'tentura.test.mcpPrompts': {
    for (final prompt in prompts) prompt.name: prompt,
  },
};

final class McpTestTool {
  McpTestTool(
    this.name, {
    this.title = 'Test tool',
    this.requiredScopes = const [],
    this.readOnlyHint = true,
    this.openWorldHint = false,
    this.destructiveHint = false,
    this.inputSchema = const {'type': 'object'},
    this.outputSchema = const {'type': 'object'},
    this.run,
  });

  final String name;
  final String title;
  final List<String> requiredScopes;
  final bool readOnlyHint;
  final bool openWorldHint;
  final bool destructiveHint;
  final Map<String, Object?> inputSchema;
  final Map<String, Object?> outputSchema;
  final Map<String, Object?> Function(Map<String, Object?>)? run;
  int invocations = 0;

  ({
    String title,
    List<String> requiredScopes,
    bool readOnlyHint,
    bool openWorldHint,
    bool destructiveHint,
    Map<String, Object?> inputSchema,
    Map<String, Object?> outputSchema,
    Map<String, Object?> Function(Map<String, Object?>) invoke,
  })
  get entry => (
    title: title,
    requiredScopes: requiredScopes,
    readOnlyHint: readOnlyHint,
    openWorldHint: openWorldHint,
    destructiveHint: destructiveHint,
    inputSchema: inputSchema,
    outputSchema: outputSchema,
    invoke: (arguments) {
      invocations++;
      return run?.call(arguments) ?? {'performed': true};
    },
  );
}

Future<http.Response> listMcpTools(
  McpProbe probe,
  String token, {
  String revision = '2025-11-25',
}) => probe.post('tools/list', token: token, revision: revision);

List<Map<String, Object?>> listedMcpTools(http.Response response) {
  final tools = requireResult(response)['tools'];
  expect(tools, isA<List<Object?>>());
  return (tools! as List<Object?>).cast<Map<String, Object?>>();
}

Iterable<Object?> listedMcpToolNames(http.Response response) =>
    listedMcpTools(response).map((tool) => tool['name']);

void expectMcpError(http.Response response, int code, {int statusCode = 200}) {
  expect(response.statusCode, statusCode, reason: response.body);
  final body = jsonDecode(response.body) as Map<String, Object?>;
  expect(body['jsonrpc'], '2.0');
  expect(body['id'], 'mcp-probe');
  expect(body, isNot(contains('result')));
  expect(body['error'], containsPair('code', code));
}

/// Retirement must reject the name, not merely reject a particular payload.
Map<String, Object?> expectUnknownTool(http.Response response) {
  expectMcpError(response, -32602);
  final body = jsonDecode(response.body) as Map<String, Object?>;
  final error = body['error']! as Map<String, Object?>;
  expect(error, containsPair('message', 'Unknown tool'));
  return error;
}
