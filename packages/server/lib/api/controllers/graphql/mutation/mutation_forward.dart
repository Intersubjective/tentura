import 'dart:convert' show json;

import 'package:tentura_server/domain/entity/forward_delivery_result.dart';
import 'package:tentura_server/domain/use_case/phantom_forward_delivery_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';

import '../custom_types.dart';
import '../gql_nodel_base.dart';
import '../input/_input_types.dart';

final class MutationForward extends GqlNodeBase {
  MutationForward({ForwardCase? forwardCase})
    : _forwardCase = forwardCase ?? GetIt.I<ForwardCase>();

  final ForwardCase _forwardCase;

  final _note = InputFieldString(fieldName: 'note');
  final _context = InputFieldString(fieldName: 'context');
  final _parentEdgeId = InputFieldString(fieldName: 'parentEdgeId');
  final _perRecipientNotes = InputFieldString(fieldName: 'perRecipientNotes');
  final _offerId = InputFieldString(fieldName: 'offeredForwardId');
  final _offerMergeId = InputFieldString(fieldName: 'offeredForwardMergeId');
  static final _preapprove = InputFieldBool(fieldName: 'preapprove');
  final _message = InputFieldString(fieldName: 'message');

  static final _reasons = GraphQLFieldInput(
    'reasons',
    GraphQLListType(graphQLString.nonNullable()),
    defaultsToNull: true,
  );

  static List<String>? _reasonsFromArgs(Map<String, dynamic> args) {
    final raw = args['reasons'];
    if (raw == null) return null;
    return List<String>.from(raw as List);
  }

  List<GraphQLObjectField<dynamic, dynamic>> get all => [
    forward,
    forwardCancel,
    forwardPreapprovalRevoke,
    forwardUpdate,
    cantHelp,
    forwardMarkRead,
  ];

  /// #486 — «Can't help» on a forwarded Request; the author is told.
  GraphQLObjectField<dynamic, dynamic> get cantHelp => GraphQLObjectField(
    'beaconCantHelp',
    graphQLBoolean.nonNullable(),
    arguments: [InputFieldId.field, _message.fieldNullable],
    resolve: (_, args) => _forwardCase.cantHelp(
      beaconId: InputFieldId.fromArgsNonNullable(args),
      userId: getCredentials(args).sub,
      message: _message.fromArgs(args) ?? '',
    ),
  );

  /// Stamps the caller's own forward edge(s) for the Request as read.
  GraphQLObjectField<dynamic, dynamic> get forwardMarkRead =>
      GraphQLObjectField(
        'beaconForwardMarkRead',
        graphQLBoolean.nonNullable(),
        arguments: [InputFieldId.field],
        resolve: (_, args) => _forwardCase.markForwardRead(
          beaconId: InputFieldId.fromArgsNonNullable(args),
          userId: getCredentials(args).sub,
        ),
      );

  GraphQLObjectField<dynamic, dynamic> get forwardPreapprovalRevoke =>
      GraphQLObjectField(
        'beaconForwardPreapprovalRevoke',
        graphQLBoolean.nonNullable(),
        arguments: [InputFieldId.field],
        resolve: (_, args) => _forwardCase.revokePreapproval(
          edgeId: InputFieldId.fromArgsNonNullable(args),
          senderId: getCredentials(args).sub,
        ),
      );

  GraphQLObjectField<dynamic, dynamic> get forwardCancel => GraphQLObjectField(
    'beaconForwardCancel',
    graphQLBoolean.nonNullable(),
    arguments: [InputFieldId.field],
    resolve: (_, args) => _forwardCase.cancelForward(
      edgeId: InputFieldId.fromArgsNonNullable(args),
      senderId: getCredentials(args).sub,
    ),
  );

  GraphQLObjectField<dynamic, dynamic> get forwardUpdate => GraphQLObjectField(
    'beaconForwardUpdate',
    graphQLBoolean.nonNullable(),
    arguments: [
      InputFieldId.field,
      _note.fieldNullable,
      _reasons,
    ],
    resolve: (_, args) => _forwardCase.updateForward(
      edgeId: InputFieldId.fromArgsNonNullable(args),
      senderId: getCredentials(args).sub,
      note: _note.fromArgs(args) ?? '',
      reasonSlugs: _reasonsFromArgs(args),
    ),
  );

  GraphQLObjectField<dynamic, dynamic> get forward => GraphQLObjectField(
    'beaconForward',
    gqlTypeForwardDeliveryResult.nonNullable(),
    arguments: [
      InputFieldId.field,
      InputFieldRecipientIds.field,
      _note.fieldNullable,
      _perRecipientNotes.fieldNullable,
      _preapprove.fieldNullable,
      _context.fieldNullable,
      _parentEdgeId.fieldNullable,
      InputFieldAttributionParentEdgeIds.field,
      _reasons,
      InputFieldForwardRecipientReasons.field,
      InputFieldForwardRecipientBandProvenance.field,
      _offerId.fieldNullable,
      _offerMergeId.fieldNullable,
    ],
    resolve: (_, args) {
      final senderId = getCredentials(args).sub;
      final beaconId = InputFieldId.fromArgsNonNullable(args);
      final recipientIds = InputFieldRecipientIds.fromArgs(args);
      final preapprove = _preapprove.fromArgsNonNullable(args);
      final offeredForwardId = _offerId.fromArgs(args);
      final mergeId = _offerMergeId.fromArgs(args);
      if (offeredForwardId != null) {
        if (preapprove) {
          throw ArgumentError('Saved forwards cannot change pre-approval');
        }
        if (recipientIds.length > 1 || mergeId == null || mergeId.isEmpty) {
          throw ArgumentError(
            'A saved offer requires a merge id and accepts at most one recipient',
          );
        }
        return GetIt.I<PhantomForwardDeliveryCase>()
            .confirmForward(
              senderId: senderId,
              id: offeredForwardId,
              mergeId: mergeId,
              expectedTarget: (
                beaconId: beaconId,
                recipientId: recipientIds.singleOrNull,
              ),
            )
            .then(_forwardDeliveryResultToGqlMap);
      }
      if (mergeId != null) {
        throw ArgumentError('A merge id requires a saved offer');
      }
      final recipientReasonsList = InputFieldForwardRecipientReasons.fromArgs(
        args,
      );
      final perRecipientReasonSlugs = recipientReasonsList == null
          ? null
          : {
              for (final r in recipientReasonsList) r.recipientId: r.slugs,
            };
      final recipientBandProvenanceList =
          InputFieldForwardRecipientBandProvenance.fromArgs(args);
      final perRecipientBandProvenance = recipientBandProvenanceList == null
          ? null
          : {
              for (final p in recipientBandProvenanceList)
                p.recipientId: (
                  tier: p.tier,
                  isExploration: p.isExploration,
                ),
            };
      return _forwardCase
          .forward(
            senderId: senderId,
            beaconId: beaconId,
            recipientIds: recipientIds,
            preapprove: preapprove,
            sharedNote: _note.fromArgs(args) ?? '',
            context: _context.fromArgs(args),
            parentEdgeId: _parentEdgeId.fromArgs(args),
            attributionParentEdgeIds:
                InputFieldAttributionParentEdgeIds.fromArgs(args),
            sharedReasonSlugs: _reasonsFromArgs(args),
            perRecipientReasonSlugs: perRecipientReasonSlugs,
            perRecipientBandProvenance: perRecipientBandProvenance,
            perRecipientNotes: switch (_perRecipientNotes.fromArgs(args)) {
              final String s when s.isNotEmpty => Map<String, String>.from(
                (json.decode(s) as Map).map(
                  (k, v) => MapEntry(k.toString(), v?.toString() ?? ''),
                ),
              ),
              _ => null,
            },
          )
          .then(_forwardDeliveryResultToGqlMap);
    },
  );
}

Map<String, dynamic> _forwardDeliveryResultToGqlMap(
  ForwardDeliveryResult result,
) => {
  'batchId': result.batchId,
  'deliveredRecipientIds': result.deliveredRecipientIds,
  'availabilitySkippedRecipientIds': result.availabilitySkippedRecipientIds,
  'alreadyForwardedRecipientIds': result.alreadyForwardedRecipientIds,
  'blockedSkippedRecipientIds': result.blockedSkippedRecipientIds,
};
