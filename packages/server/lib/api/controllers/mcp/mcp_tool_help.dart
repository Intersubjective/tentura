import 'mcp_invitation_writes.dart';
import 'mcp_registry.dart';

part 'mcp_help_catalog.dart';

typedef _Schema = Map<String, Object?>;

final class _Help {
  const _Help(this.description, [this.parameters = const {}]);

  final String description;
  final Map<String, String> parameters;
}

const _optionalKey =
    'Optional retry key: 1–128 ASCII letters, digits, underscores or hyphens. '
    'Generated if omitted.';

/// Document the final wire schema, including revision and developer inputs.
/// Never mutate the shared descriptors used by invocation. Unregistered test
/// tools retain their original schemas; discovery tests require catalogue
/// entries for all tools on the real routers.
Map<String, Object?> mcpToolHelp(
  String name,
  McpToolDescription tool,
  _Schema input,
) {
  final help = _catalog[name];
  if (help == null) return {'inputSchema': input};
  final properties = input['properties'] as _Schema?;
  final actor = properties?.containsKey('act_as') == true
      ? ' Use act_as from dev_users_list.'
      : '';
  // Match McpToolCall: outward invitations always need approval; other
  // guarded writes depend on policy and the content being shared.
  final effect = switch (tool) {
    _ when tool.readOnlyHint => 'Read-only; no confirmation.',
    _ when invitationWrites[name]?.outward == true =>
      'Writes; user confirmation required.',
    _ when properties?.containsKey('confirm') == true =>
      'Writes; get user confirmation if prompted.',
    _ => 'Writes; no confirmation required.',
  };
  return {
    'description': '${help.description}$actor $effect',
    'inputSchema': _describe(input, help.parameters, ''),
  };
}

_Schema _describe(
  _Schema schema,
  Map<String, String> parameters,
  String prefix,
) {
  return {
    ...schema,
    if (schema['properties'] case final _Schema properties)
      'properties': {
        for (final MapEntry(:key, :value) in properties.entries)
          key: _parameter(value! as _Schema, parameters, '$prefix$key'),
      },
    for (final key in ['items', 'additionalProperties'])
      if (schema[key] case final _Schema nested)
        key: _describe(nested, parameters, prefix),
  };
}

_Schema _parameter(
  _Schema schema,
  Map<String, String> parameters,
  String path,
) {
  final text = parameters[path] ?? _common[path] ?? schema['description'];
  return {
    ..._describe(schema, parameters, '$path.'),
    if (text != null)
      'description': [
        text,
        ..._limits(schema),
        if (schema['items'] case final _Schema items)
          for (final limit in _limits(items)) 'Each item: $limit',
      ].join(' '),
  };
}

// Derive bounds from the actual schema so the prose follows limit changes.
Iterable<String> _limits(_Schema schema) sync* {
  for (final (low, high, unit) in [
    ('minimum', 'maximum', ''),
    ('minLength', 'maxLength', ' characters'),
    ('minItems', 'maxItems', ' items'),
  ]) {
    final min = schema[low];
    final max = schema[high];
    if (min != null && max != null) {
      yield '$min–$max$unit.';
    } else if (max != null) {
      yield 'At most $max$unit.';
    } else if (min != null) {
      yield min == 1 && unit.isNotEmpty ? 'Nonempty.' : 'At least $min$unit.';
    }
  }
  if (schema['uniqueItems'] == true) yield 'No duplicates.';
  if (schema['default'] case final value?) yield 'Default: $value.';
}
