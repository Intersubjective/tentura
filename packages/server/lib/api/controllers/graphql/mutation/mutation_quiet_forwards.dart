import 'package:tentura_server/domain/use_case/quiet_forwards_case.dart';

import '../custom_types.dart';
import '../gql_nodel_base.dart';
import '../input/_input_types.dart';
import '../mappers/gql_v2_dto_maps.dart';

/// The caller's answers about their own quiet forwards. An id of somebody
/// else's offer or change is answered like an unknown one.
final class MutationQuietForwards extends GqlNodeBase {
  MutationQuietForwards({QuietForwardsCase? useCase})
    : _case = useCase ?? GetIt.I<QuietForwardsCase>();

  final QuietForwardsCase _case;

  final _offerId = InputFieldString(fieldName: 'offerId');
  final _senderId = InputFieldString(fieldName: 'senderId');
  final _changeId = InputFieldString(fieldName: 'changeId');

  List<GraphQLObjectField<dynamic, dynamic>> get all => [
    acceptOffer,
    declineOffer,
    quietSender,
    undoQuietSender,
    showAsUsual,
  ];

  GraphQLObjectField<dynamic, dynamic> get acceptOffer => GraphQLObjectField(
    'silencedForwardsAcceptOffer',
    gqlTypeQuietOfferAcceptance.nonNullable(),
    arguments: [_offerId.field],
    resolve: (_, args) async {
      final quiet = await _case.acceptOffer(
        userId: getCredentials(args).sub,
        offerId: _offerId.fromArgsNonNullable(args),
      );
      return {
        'applied': quiet != null,
        'silenced': quiet == null ? null : activeQuietToGqlMap(quiet),
      };
    },
  );

  GraphQLObjectField<dynamic, dynamic> get declineOffer => GraphQLObjectField(
    'silencedForwardsDeclineOffer',
    gqlTypeQuietForwardsChange.nonNullable(),
    arguments: [_offerId.field],
    resolve: (_, args) async => {
      'applied': await _case.declineOffer(
        userId: getCredentials(args).sub,
        offerId: _offerId.fromArgsNonNullable(args),
      ),
    },
  );

  GraphQLObjectField<dynamic, dynamic> get quietSender => GraphQLObjectField(
    'silencedForwardsSilenceSender',
    gqlTypeQuietSenderChange.nonNullable(),
    arguments: [_senderId.field],
    resolve: (_, args) async => {
      'changeId': await _case.quietSender(
        userId: getCredentials(args).sub,
        senderId: _senderId.fromArgsNonNullable(args),
      ),
    },
  );

  GraphQLObjectField<dynamic, dynamic> get undoQuietSender =>
      GraphQLObjectField(
        'silencedForwardsUndoSilenceSender',
        gqlTypeQuietForwardsChange.nonNullable(),
        arguments: [_changeId.field],
        resolve: (_, args) async => {
          'applied': await _case.undoQuietSender(
            userId: getCredentials(args).sub,
            changeId: _changeId.fromArgsNonNullable(args),
          ),
        },
      );

  GraphQLObjectField<dynamic, dynamic> get showAsUsual => GraphQLObjectField(
    'silencedForwardsShowAsUsual',
    gqlTypeQuietForwardsChange.nonNullable(),
    arguments: [_senderId.field],
    resolve: (_, args) async {
      await _case.showAsUsual(
        userId: getCredentials(args).sub,
        senderId: _senderId.fromArgsNonNullable(args),
      );
      return {'applied': true};
    },
  );
}
