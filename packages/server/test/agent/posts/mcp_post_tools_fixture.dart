import '../mcp/mcp_coverage_fixture.dart';

// The inventory binds a client action to its MCP spelling. Before a row is
// implemented, still send a conventional probe to the real dispatcher so a
// missing action fails at the HTTP boundary, not during fixture setup.
enum PostAction {
  firstResponses('gql.PostFirstResponsesFetch', 'first_responses'),
  leave('gql.PostLeave', 'leave'),
  returnTo('gql.PostReturn', 'return'),
  mute('gql.BeaconMuteSet', 'mute'),
  unmute('gql.BeaconMuteClear', 'unmute'),
  shorten('gql.PostShorten', 'shorten'),
  close('gql.PostClose', 'close'),
  state('gql.BeaconKindFetch', 'get'),
  participation('screen.PostViewHostScreen', 'get');

  const PostAction(this.id, this._probe);
  final String id;
  final String _probe;

  String get tool {
    final tools = _byAction[id] ?? const <String>[];
    if (tools.isEmpty) return 'tentura_post_$_probe';
    return tools.firstWhere(
      (name) => name.endsWith('_$_probe'),
      orElse: () => tools.first,
    );
  }
}

final _byAction = {
  for (final row in inventoryRows(readInventory()))
    row['id']: names(
      row,
      'tools',
    ).where((name) => name.startsWith('tentura_')).toList(),
};
