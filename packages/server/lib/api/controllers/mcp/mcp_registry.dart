import 'dart:async';
import 'dart:collection';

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

typedef McpResource = ({String uri, String name, String mimeType, String text});
typedef McpPrompt = ({String name, String title, String text});

/// Registration is fixed for the lifetime of the controller.
final class McpRegistry {
  McpRegistry({
    Map<String, McpTool> tools = const {},
    Map<String, McpResource> resources = const {},
    Map<String, McpPrompt> prompts = const {},
  }) : tools = Map.unmodifiable(SplayTreeMap.of(tools)),
       resources = Map.unmodifiable(resources),
       prompts = Map.unmodifiable(prompts);

  const McpRegistry.empty()
    : tools = const {},
      resources = const {},
      prompts = const {};

  final Map<String, McpTool> tools;
  final Map<String, McpResource> resources;
  final Map<String, McpPrompt> prompts;
}
