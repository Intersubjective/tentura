import 'package:tentura_server/domain/entity/forward_removal.dart';
import 'package:tentura_server/domain/use_case/forward_removal_case.dart';

import '../custom_types.dart';
import '../gql_nodel_base.dart';
import '../input/_input_types.dart';

/// The viewer's own removals from Activity. The viewer is always the caller,
/// and what an Undo restores is known to the server alone.
final class MutationForwardRemoval extends GqlNodeBase {
  MutationForwardRemoval({ForwardRemovalCase? removals})
    : _removals = removals ?? GetIt.I<ForwardRemovalCase>();

  final ForwardRemovalCase _removals;

  final _beaconId = InputFieldString(fieldName: 'beaconId');
  final _decisionId = InputFieldString(fieldName: 'decisionId');
  final _privateNote = InputFieldString(fieldName: 'privateNote');

  List<GraphQLObjectField<dynamic, dynamic>> get all => [
    remove,
    notForMe,
    undo,
    returnToInbox,
  ];

  /// `privateNote` replaces the viewer's note on the item; without it the note
  /// stays as it is.
  GraphQLObjectField<dynamic, dynamic> get remove => GraphQLObjectField(
    'forwardRemove',
    gqlTypeForwardRemoval.nonNullable(),
    arguments: [_beaconId.field, _privateNote.fieldNullable],
    resolve: (_, args) => _removals
        .remove(
          userId: getCredentials(args).sub,
          beaconId: _beaconId.fromArgsNonNullable(args),
          privateNote: _privateNote.fromArgs(args),
        )
        .then(_removalToGqlMap),
  );

  /// Of an item, in one step, or of a removal the viewer has just made.
  GraphQLObjectField<dynamic, dynamic> get notForMe => GraphQLObjectField(
    'forwardNotForMe',
    gqlTypeForwardRemoval.nonNullable(),
    arguments: [_beaconId.fieldNullable, _decisionId.fieldNullable],
    resolve: (_, args) async {
      final userId = getCredentials(args).sub;
      return _removalToGqlMap(
        await switch ((_beaconId.fromArgs(args), _decisionId.fromArgs(args))) {
          (final beaconId?, null) => _removals.removeAsNotForMe(
            userId: userId,
            beaconId: beaconId,
          ),
          (null, final decisionId?) => _removals.markNotForMe(
            userId: userId,
            decisionId: decisionId,
          ),
          _ => throw ArgumentError('Expected either beaconId or decisionId'),
        },
      );
    },
  );

  GraphQLObjectField<dynamic, dynamic> get undo => GraphQLObjectField(
    'forwardRemovalUndo',
    gqlTypeForwardRemoval.nonNullable(),
    arguments: [_decisionId.field],
    resolve: (_, args) async {
      final decisionId = _decisionId.fromArgsNonNullable(args);
      return _appliedToGqlMap(
        applied: await _removals.undo(
          userId: getCredentials(args).sub,
          decisionId: decisionId,
        ),
        decisionId: decisionId,
      );
    },
  );

  /// «Return to inbox» in the list of removed items.
  GraphQLObjectField<dynamic, dynamic> get returnToInbox => GraphQLObjectField(
    'forwardRemovalReturn',
    gqlTypeForwardRemoval.nonNullable(),
    arguments: [_beaconId.field],
    resolve: (_, args) async => _appliedToGqlMap(
      applied: await _removals.returnToInbox(
        userId: getCredentials(args).sub,
        beaconId: _beaconId.fromArgsNonNullable(args),
      ),
    ),
  );
}

Map<String, dynamic> _removalToGqlMap(ForwardRemoval? removal) => {
  ..._appliedToGqlMap(
    applied: removal != null,
    decisionId: removal?.decisionId,
  ),
  if (removal != null)
    'forwarders': [
      for (final person in removal.forwarders)
        {'id': person.id, 'displayName': person.displayName},
    ],
};

Map<String, dynamic> _appliedToGqlMap({
  required bool applied,
  String? decisionId,
}) => {
  'applied': applied,
  'decisionId': decisionId,
  'forwarders': const <Object>[],
};
