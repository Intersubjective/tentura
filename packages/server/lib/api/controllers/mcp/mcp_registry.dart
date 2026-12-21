import 'dart:async';
import 'dart:collection';

import 'package:tentura_server/domain/use_case/agent_bearer_case.dart';

typedef McpTool =
    _McpTool<FutureOr<Map<String, Object?>> Function(Map<String, Object?>)>;
typedef McpPrincipalTool =
    _McpTool<
      FutureOr<Map<String, Object?>> Function(
        AuthenticatedAgent,
        Map<String, Object?>,
      )
    >;
typedef McpToolDescription = _McpTool<Object>;

typedef _McpTool<Invoke> = ({
  String title,
  List<String> requiredScopes,
  bool readOnlyHint,
  bool openWorldHint,
  bool destructiveHint,
  Map<String, Object?> inputSchema,
  Map<String, Object?> outputSchema,
  Invoke invoke,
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
    Map<String, McpPrincipalTool> principalTools = const {},
    Map<String, McpResource> resources = const {},
    Map<String, McpPrompt> prompts = const {},
    Map<String, Map<String, String>> promptTranslations = const {},
  }) : tools = Map.unmodifiable(SplayTreeMap.of(tools)),
       _agentTools = Map.unmodifiable(agentTools),
       _principalTools = Map.unmodifiable(principalTools),
       resources = Map.unmodifiable(resources),
       prompts = Map.unmodifiable(prompts),
       _promptTranslations = Map.unmodifiable({
         for (final entry in promptTranslations.entries)
           entry.key: Map<String, String>.unmodifiable(entry.value),
       });

  const McpRegistry.empty()
    : instructions = null,
      tools = const {},
      _agentTools = const {},
      _principalTools = const {},
      resources = const {},
      prompts = const {},
      _promptTranslations = const {};

  final String? instructions;
  final Map<String, McpTool> tools;
  final Map<String, McpAgentTool> _agentTools;
  final Map<String, McpPrincipalTool> _principalTools;
  final Map<String, McpResource> resources;
  final Map<String, McpPrompt> prompts;
  final Map<String, Map<String, String>> _promptTranslations;

  String? promptText(Object? name, Object? arguments) {
    final prompt = prompts[name];
    if (prompt == null) return null;
    final translations = _promptTranslations[name];
    if (translations == null) return prompt.text;
    if (arguments == null) return prompt.text;
    if (arguments is! Map<String, Object?>) return null;
    if (!arguments.containsKey('lang')) return prompt.text;
    return switch (arguments['lang']) {
      'en' => prompt.text,
      final String lang => translations[lang],
      _ => null,
    };
  }

  /// Developer discovery must not resolve or invent a puppet. Principal
  /// tools have descriptors available before an account is bound to them.
  Map<String, McpToolDescription> describeTools(AuthenticatedAgent? agent) =>
      SplayTreeMap.of({
        ...tools,
        ..._principalTools,
        if (agent != null)
          for (final MapEntry(key: name, value: bind) in _agentTools.entries)
            name: bind(agent),
      });

  McpTool? toolFor(String name, AuthenticatedAgent agent) {
    if (_agentTools[name] case final bind?) return bind(agent);
    if (_principalTools[name] case final tool?) {
      return (
        title: tool.title,
        requiredScopes: tool.requiredScopes,
        readOnlyHint: tool.readOnlyHint,
        openWorldHint: tool.openWorldHint,
        destructiveHint: tool.destructiveHint,
        inputSchema: tool.inputSchema,
        outputSchema: tool.outputSchema,
        invoke: (arguments) => tool.invoke(agent, arguments),
      );
    }
    return tools[name];
  }
}
