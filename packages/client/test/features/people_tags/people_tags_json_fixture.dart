import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';

/// Maps an untyped person tag JSON fixture (e.g. a server fixture's stdout)
/// to its entity. Production code maps the typed GraphQL classes instead.
PersonTag personTagFromJsonFixture(Map<String, dynamic> json) => PersonTag(
  id: json['id']! as String,
  name: json['name']! as String,
  glyph: json['glyph']! as String,
  color: json['color']! as int,
  ord: json['ord']! as int,
  count: json['count'] as int? ?? 0,
  countOffField: json['countOffField'] as int? ?? 0,
);

/// The API response shape, for tests that exercise the production mapper.
Map<String, dynamic> personTagWireFixture({
  required String id,
  required String name,
  required int ord,
}) => {
  '__typename': 'v2_PersonTag',
  'id': id,
  'name': name,
  'glyph': name[0],
  'color': 0,
  'ord': ord,
  'count': 0,
  'countOffField': 0,
};
