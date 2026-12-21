import 'dart:io';

import '../grants/agent_grants_pg_fixture.dart';
import 'mcp_field_tags_fixture.dart';

// Run the actual client operation, resolving its GraphQL fragment import as
// the client build does. A reduced selection would miss schema drift.
const _client = '../client/lib';
final _anchorsFetch =
    File(
      '$_client/features/constellation/data/gql/constellation_anchors_fetch.graphql',
    ).readAsStringSync().replaceFirst(
      "# import '/data/gql/image_model_v2.graphql'",
      File('$_client/data/gql/image_model_v2.graphql').readAsStringSync(),
    );

extension FieldAnchorsApp on KnowledgeViewer {
  Future<List<JsonObject>> appAnchors() async {
    final field = appResult<JsonObject>(
      await mcp.graphqlSuccess(jwt, _anchorsFetch, 'constellationField'),
    );
    final projection = field['anchorProjection']! as JsonObject;
    return [
      for (final anchor in jsonRows(projection['anchors']))
        {
          for (final key in ['targetId', 'xUnits', 'yUnits']) key: anchor[key],
        },
    ];
  }
}
