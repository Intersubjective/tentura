@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';

import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';

const _legacy = '2025-11-25';
const _current = '2026-07-28';
const _missingScope = 'people.write';
const _resource = (
  uri: 'tentura://conformance/guide',
  name: 'Conformance guide',
  mimeType: 'text/plain',
  text: 'Start here.',
);
const _prompt = (
  name: 'conformance_prompt',
  title: 'Conformance prompt',
  text: 'Summarize the guide.',
);
const _methods = [
  'ping',
  'tools/list',
  'tools/call',
  'resources/list',
  'resources/read',
  'prompts/list',
  'prompts/get',
];

Future<void> main() {
  final readable = McpTestTool(
    'conformance_read',
    requiredScopes: ['tentura.read'],
  );
  final scoped = McpTestTool(
    'conformance_scoped',
    requiredScopes: [_missingScope],
  );
  final context = mcpRegistryContext(
    tools: [readable, scoped],
    resources: [_resource],
    prompts: [_prompt],
  );

  return McpPgFixture.register('conformance', (fixture) {
    late String liveToken;
    late String revokedToken;
    late String limitedToken;
    late Uri baseUrl;
    _Fault? fault;
    late List<_Reply> altered;
    final listed = <(String, String), Set<Object?>>{};

    setUp(() async {
      final harness = fixture();
      revokedToken = (await harness.issue()).access;
      final revoked = await harness.oauth.query(
        '''
UPDATE public.agent_grant AS g SET revoked_at = clock_timestamp()
FROM public.agent_token_family AS f JOIN public.agent_token AS t
  ON t.family_id = f.id
WHERE g.id = f.grant_id AND t.token_hash = @hash
''',
        {'hash': tokenHash(revokedToken)},
      );
      expect(revoked.affectedRows, 1);
      await harness.oauth.query('DELETE FROM public.oauth_authorize_tx');
      liveToken = (await harness.issue()).access;
      await harness.oauth.query('DELETE FROM public.oauth_authorize_tx');
      limitedToken = (await harness.issue(scopes: ['tentura.read'])).access;

      final server = await shelf_io.serve(
        (request) async {
          if (request.method != 'POST' || request.url.path != 'mcp') {
            return harness.oauth.api(request);
          }

          final body = await request.readAsString();
          final before = readable.invocations + scoped.invocations;
          final response = await harness.oauth.api(
            Request(
              request.method,
              request.requestedUri,
              headers: request.headers,
              body: body,
              context: {...request.context, ...context},
            ),
          );
          final responseBody = await response.readAsString();
          final row = _Reply(
            request: request,
            body: body,
            response: response,
            responseBody: responseBody,
            invocations: readable.invocations + scoped.invocations - before,
          );

          if (row.bearer == 'Bearer $liveToken' && row.status == 200) {
            for (final (collection, field) in [
              ('tools', 'name'),
              ('resources', 'uri'),
              ('prompts', 'name'),
            ]) {
              final entries = row.result?[collection];
              if (row.method == '$collection/list' &&
                  entries is List<Object?>) {
                listed
                    .putIfAbsent((row.revision, collection), () => {})
                    .addAll(
                      entries.whereType<Map<String, Object?>>().map(
                        (entry) => entry[field],
                      ),
                    );
              }
            }
          }
          final replacement = fault?.call(row);
          if (replacement != null) {
            altered.add(row);
            return replacement;
          }
          return response.change(body: responseBody);
        },
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => server.close(force: true));
      baseUrl = Uri(scheme: 'http', host: '127.0.0.1', port: server.port);
    });

    Future<ProcessResult> runSuite({_Fault? replace}) {
      fault = replace;
      altered = [];
      listed.clear();
      return Process.run(
        'timeout',
        [
          '--kill-after=2s',
          '25s',
          Platform.resolvedExecutable,
          'tool/mcp_conformance/main.dart',
          '--base-url',
          baseUrl.toString(),
        ],
        environment: {
          'MCP_CONFORMANCE_ACCESS_TOKEN': liveToken,
          'MCP_CONFORMANCE_REVOKED_GRANT_TOKEN': revokedToken,
          'MCP_CONFORMANCE_LIMITED_ACCESS_TOKEN': limitedToken,
        },
      );
    }

    Future<String?> verifyFault(
      String scenario, {
      required bool Function(_Reply) onReply,
      required Response Function(_Reply) replace,
      required Pattern checkName,
      bool mustAvoidToolInvocation = false,
    }) async {
      final run = await runSuite(
        replace: (row) => onReply(row) ? replace(row) : null,
      );
      final failures = _lines(run.stderr, 'FAIL ');
      if (run.exitCode != 1 ||
          !failures.any((line) => line.contains(checkName)) ||
          _lines(run.stdout, 'PASS ').isEmpty) {
        return '$scenario: expected a named FAIL and exit 1, got exit '
            '${run.exitCode}, FAIL lines $failures'
            '${run.exitCode > 1 ? '\n${run.stderr}' : ''}';
      }
      if (altered.isEmpty) {
        return '$scenario: the CLI did not receive the fault';
      }
      if (mustAvoidToolInvocation &&
          altered.any((row) => row.invocations != 0)) {
        return '$scenario: a tool was invoked despite the mismatched header';
      }
      return null;
    }

    test(
      'reports a PASS for every method on each supported revision',
      () async {
        final run = await runSuite();
        expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
        expect(_lines(run.stderr, 'FAIL '), isEmpty);
        final passes = _lines(run.stdout, 'PASS ');
        final missing = [
          for (final (revision, opening) in [
            (_legacy, 'initialize'),
            (_current, 'server/discover'),
          ])
            for (final method in [opening, ..._methods])
              if (!passes.any(
                (line) => line.contains(revision) && line.contains(method),
              ))
                '$revision $method',
        ];
        expect(
          missing,
          isEmpty,
          reason: 'Missing PASS reports:\n${missing.join('\n')}',
        );
      },
    );

    for (final revision in [_legacy, _current]) {
      test('rejects invalid $revision method results', () async {
        final problems = <String?>[];
        for (final (method, invalidFields) in <(String, Map<String, Object?>?)>[
          if (revision == _legacy)
            ('initialize', {'protocolVersion': _current}),
          if (revision == _current) ...[
            ('server/discover', {'resultType': 'partial'}),
            (
              'server/discover',
              {
                'supportedVersions': [_legacy],
              },
            ),
          ],
          ('ping', {'unexpected': true}),
          ('tools/list', {'tools': <String, Object?>{}}),
          ('tools/call', null),
          ('resources/list', {'resources': <String, Object?>{}}),
          (
            'resources/read',
            {
              'contents': [
                {
                  'uri': 'tentura://wrong/guide',
                  'mimeType': _resource.mimeType,
                  'text': _resource.text,
                },
              ],
            },
          ),
          ('prompts/list', {'prompts': <String, Object?>{}}),
          ('prompts/get', {'messages': <String, Object?>{}}),
        ]) {
          problems.add(
            await verifyFault(
              '$revision $method returning ${invalidFields ?? 'an RPC error'}',
              onReply: (row) =>
                  row.revision == revision &&
                  row.bearer == 'Bearer $liveToken' &&
                  row.method == method &&
                  row.status == 200 &&
                  row.result != null &&
                  switch (method) {
                    'tools/call' =>
                      listed[(revision, 'tools')]?.contains(
                            row.param('name'),
                          ) ??
                          false,
                    'resources/read' =>
                      listed[(revision, 'resources')]?.contains(
                            row.param('uri'),
                          ) ??
                          false,
                    'prompts/get' =>
                      listed[(revision, 'prompts')]?.contains(
                            row.param('name'),
                          ) ??
                          false,
                    _ => true,
                  },
              replace: (row) => invalidFields == null
                  ? row.rpcResponse({
                      'error': {'code': -32603, 'message': 'Tool failed'},
                    })
                  : row.rpcResponse({
                      'result': {...row.result!, ...invalidFields},
                    }),
              checkName: method,
            ),
          );
        }
        if (revision == _legacy) {
          problems.add(
            await verifyFault(
              'initialize issuing a session',
              onReply: (row) =>
                  row.revision == revision && row.method == 'initialize',
              replace: (row) => row.response.change(
                headers: {'mcp-session-id': 'unexpected-session'},
                body: row.responseBody,
              ),
              checkName: 'initialize',
            ),
          );
        }
        expect(
          problems.nonNulls,
          isEmpty,
          reason: problems.nonNulls.join('\n'),
        );
      });

      test('rejects wrong $revision JSON-RPC error codes and ids', () async {
        final problems = <String?>[];
        for (final (description, code, method, checkName) in [
          (
            'malformed JSON',
            -32700,
            null,
            RegExp('parse|malformed|-32700', caseSensitive: false),
          ),
          (
            'invalid JSON-RPC version',
            -32600,
            null,
            RegExp('invalid request|jsonrpc|-32600', caseSensitive: false),
          ),
          (
            'unknown method',
            -32601,
            null,
            RegExp(
              'unknown method|method not found|-32601',
              caseSensitive: false,
            ),
          ),
          (
            'unknown tool',
            -32602,
            'tools/call',
            RegExp('unknown tool|tools/call|-32602', caseSensitive: false),
          ),
          (
            'unknown resource',
            -32002,
            'resources/read',
            RegExp(
              'unknown resource|resources/read|-32002',
              caseSensitive: false,
            ),
          ),
          (
            'unknown prompt',
            -32602,
            'prompts/get',
            RegExp('unknown prompt|prompts/get|-32602', caseSensitive: false),
          ),
        ]) {
          for (final wrongId in [false, true]) {
            problems.add(
              await verifyFault(
                '$revision $description with the wrong ${wrongId ? 'id' : 'error code'}',
                onReply: (row) =>
                    row.revision == revision &&
                    row.bearer == 'Bearer $liveToken' &&
                    row.status == 200 &&
                    row.errorCode == code &&
                    switch (method) {
                      'tools/call' =>
                        row.method == method &&
                            row.param('name') is String &&
                            ![
                              readable.name,
                              scoped.name,
                            ].contains(row.param('name')),
                      'resources/read' =>
                        row.method == method &&
                            row.param('uri') is String &&
                            row.param('uri') != _resource.uri,
                      'prompts/get' =>
                        row.method == method &&
                            row.param('name') is String &&
                            row.param('name') != _prompt.name,
                      _ =>
                        code != -32600 ||
                            row.rpc != null && row.rpc!['jsonrpc'] != '2.0',
                    },
                replace: (row) => row.rpcResponse(
                  {
                    if (wrongId) 'id': 'wrong-response-id',
                    'error': {
                      'code': wrongId ? code : -32603,
                      'message': description,
                    },
                  },
                ),
                checkName: checkName,
              ),
            );
          }
        }
        expect(
          problems.nonNulls,
          isEmpty,
          reason: problems.nonNulls.join('\n'),
        );
      });

      test(
        'rejects invalid $revision authentication and scope responses',
        () async {
          final problems = <String?>[];
          for (final (name, bearer, checkName) in [
            (
              'anonymous',
              null,
              RegExp('anonymous|unauthenticated|401', caseSensitive: false),
            ),
            (
              'revoked grant',
              'Bearer $revokedToken',
              RegExp('revoked|401', caseSensitive: false),
            ),
          ]) {
            for (final (defect, replace)
                in <(String, Response Function(_Reply))>[
                  (
                    'acceptance without valid credentials',
                    (_) => Response.ok('{}'),
                  ),
                  (
                    'incorrect resource metadata challenge',
                    (row) => row.changeChallenge(
                      RegExp('resource_metadata="[^"]*"'),
                      'resource_metadata="https://invalid.example/metadata"',
                    ),
                  ),
                  (
                    'incorrect scope list in the resource challenge',
                    (row) => row.changeChallenge(
                      RegExp('scope="[^"]*"'),
                      'scope="unknown.scope"',
                    ),
                  ),
                  (
                    'unexpected RPC result',
                    (row) => row.rpcResponse({'result': <String, Object?>{}}),
                  ),
                ]) {
              problems.add(
                await verifyFault(
                  '$revision $name: $defect',
                  onReply: (row) =>
                      row.revision == revision &&
                      row.status == 401 &&
                      row.bearer == bearer,
                  replace: replace,
                  checkName: checkName,
                ),
              );
            }
          }
          for (final (defect, replace) in <(String, Response Function(_Reply))>[
            ('acceptance despite missing scope', (_) => Response.ok('{}')),
            (
              'challenge naming a different scope',
              (row) => row.changeChallenge(
                RegExp('scope="[^"]*"'),
                'scope="trust.write"',
              ),
            ),
            (
              'challenge with the wrong bearer error',
              (row) => row.changeChallenge(
                'error="insufficient_scope"',
                'error="invalid_token"',
              ),
            ),
            (
              'unexpected RPC result',
              (row) => row.rpcResponse({'result': <String, Object?>{}}),
            ),
          ]) {
            problems.add(
              await verifyFault(
                '$revision limited grant: $defect',
                onReply: (row) =>
                    row.revision == revision &&
                    row.bearer == 'Bearer $limitedToken' &&
                    row.method == 'tools/call' &&
                    row.param('name') == scoped.name &&
                    row.status == 403,
                replace: replace,
                checkName: RegExp('scope|403', caseSensitive: false),
              ),
            );
          }
          expect(
            problems.nonNulls,
            isEmpty,
            reason: problems.nonNulls.join('\n'),
          );
        },
      );

      test(
        'reports when a $revision POST from a non-allowlisted Origin is accepted',
        () async {
          final oauth = fixture().oauth;
          final allowed = {oauth.origin, Uri.parse(oauth.resource).origin};
          final problem = await verifyFault(
            '$revision accepted POST from a non-allowlisted Origin',
            onReply: (row) =>
                row.request.method == 'POST' &&
                row.revision == revision &&
                row.bearer == 'Bearer $liveToken' &&
                row.request.headers['origin'] != null &&
                !allowed.contains(row.request.headers['origin']) &&
                row.status == 403 &&
                !row.response.headers.containsKey('www-authenticate'),
            replace: (_) => Response.ok('{}'),
            checkName: RegExp('origin', caseSensitive: false),
          );
          expect(problem, isNull);
        },
      );
    }

    test(
      'rejects incorrect responses to header and protocol-version mismatches',
      () async {
        final problems = <String?>[];
        for (final (header, isMismatch) in <(String, bool Function(_Reply))>[
          (
            'Mcp-Method',
            (row) {
              final value = row.request.headers['mcp-method'];
              return value != null && row.method != null && value != row.method;
            },
          ),
          (
            'Mcp-Name',
            (row) {
              final value = row.request.headers['mcp-name'];
              final toolName = row.param('name');
              return row.method == 'tools/call' &&
                  row.request.headers['mcp-method'] == 'tools/call' &&
                  [readable.name, scoped.name].contains(toolName) &&
                  value != null &&
                  value != toolName;
            },
          ),
        ]) {
          for (final wrongStatus in [false, true]) {
            problems.add(
              await verifyFault(
                '$header mismatch with the wrong ${wrongStatus ? 'HTTP status' : 'RPC code'}',
                onReply: (row) =>
                    row.revision == _current &&
                    row.bearer == 'Bearer $liveToken' &&
                    row.status == 400 &&
                    row.errorCode == -32020 &&
                    isMismatch(row),
                replace: (row) => row.rpcResponse(
                  {
                    'error': {
                      'code': wrongStatus ? -32020 : -32600,
                      'message': '$header mismatch',
                    },
                  },
                  status: wrongStatus ? 200 : 400,
                ),
                checkName: RegExp(header, caseSensitive: false),
                mustAvoidToolInvocation: header == 'Mcp-Name',
              ),
            );
          }
        }
        for (final (defect, replace) in <(String, Response Function(_Reply))>[
          ('HTTP success', (_) => Response.ok('{}')),
          (
            'unexpected RPC result',
            (row) => row.rpcResponse({'result': <String, Object?>{}}),
          ),
        ]) {
          problems.add(
            await verifyFault(
              'unsupported MCP revision with $defect',
              onReply: (row) =>
                  ![_legacy, _current].contains(row.revision) &&
                  row.bearer == 'Bearer $liveToken' &&
                  row.status == 400,
              replace: replace,
              checkName: RegExp(
                'unsupported|protocol.version',
                caseSensitive: false,
              ),
            ),
          );
        }
        expect(
          problems.nonNulls,
          isEmpty,
          reason: problems.nonNulls.join('\n'),
        );
      },
    );
  });
}

typedef _Fault = Response? Function(_Reply);

final class _Reply {
  _Reply({
    required this.request,
    required this.response,
    required this.responseBody,
    required this.invocations,
    required String body,
  }) : rpc = _object(body),
       envelope = _object(responseBody);

  final Request request;
  final Response response;
  final String responseBody;
  final int invocations;
  final Map<String, Object?>? rpc;
  final Map<String, Object?>? envelope;

  String get revision => request.headers['mcp-protocol-version'] ?? _legacy;
  String? get bearer => request.headers['authorization'];
  Object? get method => rpc?['method'];
  int get status => response.statusCode;
  Map<String, Object?>? get result {
    final value = envelope?['result'];
    return value is Map<String, Object?> ? value : null;
  }

  Object? get errorCode {
    final error = envelope?['error'];
    return error is Map<String, Object?> ? error['code'] : null;
  }

  Object? param(String name) {
    final params = rpc?['params'];
    return params is Map<String, Object?> ? params[name] : null;
  }

  Response changeChallenge(Pattern oldValue, String newValue) =>
      response.change(
        headers: {
          'www-authenticate': (response.headers['www-authenticate'] ?? '')
              .replaceFirst(oldValue, newValue),
        },
        body: responseBody,
      );

  Response rpcResponse(Map<String, Object?> payload, {int? status}) {
    final headers = Map<String, String>.of(response.headers)
      ..remove('content-length')
      ..['content-type'] = 'application/json';
    return Response(
      status ?? this.status,
      headers: headers,
      body: jsonEncode({
        'jsonrpc': '2.0',
        'id': envelope?['id'] ?? rpc?['id'],
        ...payload,
      }),
    );
  }
}

Map<String, Object?>? _object(String text) {
  try {
    final decoded = jsonDecode(text);
    return decoded is Map<String, Object?> ? decoded : null;
  } on FormatException {
    return null;
  }
}

List<String> _lines(Object? output, String prefix) =>
    '$output'.split('\n').where((line) => line.startsWith(prefix)).toList();
