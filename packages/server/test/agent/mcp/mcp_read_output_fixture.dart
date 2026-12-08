import 'dart:convert';

import 'package:mockito/mockito.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/mcp/mcp_tool_call.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/port/agent_budget_port.dart';

import 'mcp_transport_fixture.dart';

const fixtureViewer = 'Uviewer';
const fixtureOtherAuthor = 'Uanna';

// The fixture tool supplies source text and provenance before serialization.
Map<String, Object?> authoredText(
  String text, {
  String? authorId = fixtureOtherAuthor,
  String? author = 'Anna K.',
}) => {'text': text, 'authorId': authorId, 'author': author};

Future<Map<String, Object?>> callReadFixture(
  Map<String, Object?> payload, {
  List<String> effectiveScopes = const ['tentura.read', 'discussions.read'],
}) async {
  final tool = McpTestTool('tentura_test_read', run: (_) => payload);
  final call = McpToolCall(
    () => throw StateError('A read tool must not open an operation'),
    _UnusedBudget(),
    const [1],
  );
  final result = await call.call(
    principal: (
      userId: fixtureViewer,
      grantId: 'grant',
      familyId: 'family',
      clientId: 'client',
      effectiveScopes: effectiveScopes,
      policy: (
        confirmMode: AgentConfirmMode.negativeOnly,
        admissionMode: AgentAdmissionMode.any,
        dailyOutwardBudget: null,
      ),
    ),
    name: tool.name,
    tool: tool.entry,
    arguments: const {},
    params: const {},
    modern: false,
  );
  final structured = result['structuredContent']! as Map<String, Object?>;
  final content = (result['content']! as List<Object?>).single;
  expect(content, containsPair('type', 'text'));
  final json = (content! as Map<String, Object?>)['text']! as String;
  expect(
    jsonDecode(json),
    structured,
    reason: 'Both MCP formats expose the same fields',
  );
  return structured;
}

final class _UnusedBudget extends Fake implements AgentBudgetPort {}
