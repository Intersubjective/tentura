import 'dart:async';
import 'dart:collection';

import 'package:tentura_server/domain/use_case/agent_bearer_case.dart';

typedef McpTool = ({
  String title,
  List<String> requiredScopes,
  bool readOnlyHint,
  bool openWorldHint,
  bool destructiveHint,
  Map<String, Object?> inputSchema,
  Map<String, Object?> outputSchema,
  FutureOr<Map<String, Object?>> Function(Map<String, Object?>) invoke,
});

typedef McpAgentTool = McpTool Function(AuthenticatedAgent);

typedef McpResource = ({String uri, String name, String mimeType, String text});
typedef McpPrompt = ({String name, String title, String text});

/// Marks static Markdown that should be rendered directly as MCP text.
final class McpMarkdown {
  const McpMarkdown(this.text);

  final String text;
}

/// Registration is fixed for the lifetime of the controller.
final class McpRegistry {
  McpRegistry({
    this.instructions,
    Map<String, McpTool> tools = const {},
    Map<String, McpAgentTool> agentTools = const {},
    Map<String, McpResource> resources = const {},
    Map<String, McpPrompt> prompts = const {},
  }) : tools = Map.unmodifiable(SplayTreeMap.of(tools)),
       _agentTools = Map.unmodifiable(agentTools),
       resources = Map.unmodifiable(resources),
       prompts = Map.unmodifiable(prompts);

  const McpRegistry.empty()
    : instructions = null,
      tools = const {},
      _agentTools = const {},
      resources = const {},
      prompts = const {};

  final String? instructions;
  final Map<String, McpTool> tools;
  final Map<String, McpAgentTool> _agentTools;
  final Map<String, McpResource> resources;
  final Map<String, McpPrompt> prompts;

  Map<String, McpTool> toolsFor(AuthenticatedAgent agent) => _agentTools.isEmpty
      ? tools
      : SplayTreeMap.of({
          ...tools,
          for (final MapEntry(key: name, value: bind) in _agentTools.entries)
            name: bind(agent),
        });
}
