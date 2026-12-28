import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';

import '../custom_types.dart';
import '../gql_nodel_base.dart';
import '../input/_input_types.dart';
import '../mappers/gql_v2_dto_maps.dart';

final class MutationBeacon extends GqlNodeBase {
  MutationBeacon({BeaconCase? beaconCase})
    : _beaconCase = beaconCase ?? GetIt.I<BeaconCase>();

  final BeaconCase _beaconCase;

  final _startAt = InputFieldDatetime(fieldName: 'startAt');

  final _endAt = InputFieldDatetime(fieldName: 'endAt');

  final _deadlineDate = InputFieldString(fieldName: 'deadlineDate');

  ({DateTime? startAt, DateTime? endAt, DateTime? deadlineDate}) _readTiming(
    Map<String, dynamic> args,
  ) {
    final startAt = _startAt.fromArgs(args);
    final endAt = _endAt.fromArgs(args);
    // BeaconCase checks the timing shape (BeaconCreationPolicy).
    final wire = _deadlineDate.fromArgs(args);
    return (
      startAt: startAt,
      endAt: endAt,
      deadlineDate: wire == null
          ? null
          : parseCalendarDate(wire, fieldName: 'deadlineDate'),
    );
  }

  final _tags = InputFieldString(fieldName: 'tags');

  final _needs = InputFieldString(fieldName: 'needs');

  final _addressLabel = InputFieldString(fieldName: 'addressLabel');

  final _draft = InputFieldBool(fieldName: 'draft');

  final _clientOpId = InputFieldString(fieldName: 'clientOpId');

  final _beaconId = InputFieldString(fieldName: 'beaconId');

  final _imageId = InputFieldString(fieldName: 'imageId');

  final _primaryNeedSlug = InputFieldString(fieldName: 'primaryNeedSlug');

  final _isDiscoverable = InputFieldBool(fieldName: 'isDiscoverable');

  final _kind = InputFieldInt(fieldName: 'kind');

  final _forwardPolicy = InputFieldInt(fieldName: 'forwardPolicy');

  final _copyPlan = InputFieldBool(fieldName: 'copyPlan');

  /// Facts ticked in the fork sheet (plan §5.6); omitted means none.
  static final _factIds = GraphQLFieldInput(
    'factIds',
    GraphQLListType(graphQLString.nonNullable()),
    defaultsToNull: true,
  );

  static List<String> _factIdsFromArgs(Map<String, dynamic> args) =>
      switch (args['factIds']) {
        final List<dynamic> ids => List<String>.from(ids),
        _ => const [],
      };

  List<GraphQLObjectField<dynamic, dynamic>> get all => [
    create,
    fork,
    update,
    updateDraft,
    publish,
    deleteById,
    beaconCancel,
    beaconForwardingOpen,
    addImage,
    removeImage,
    reorderImages,
    stageImage,
    setMedia,
  ];

  GraphQLObjectField<dynamic, dynamic> get deleteById => GraphQLObjectField(
    'beaconDeleteById',
    graphQLBoolean.nonNullable(),
    arguments: [InputFieldId.field],
    resolve: (_, args) => _beaconCase.deleteById(
      beaconId: InputFieldId.fromArgsNonNullable(args),
      userId: getCredentials(args).sub,
    ),
  );

  GraphQLObjectField<dynamic, dynamic> get beaconForwardingOpen =>
      GraphQLObjectField(
        'beaconForwardingOpen',
        graphQLBoolean,
        arguments: [InputFieldId.field],
        resolve: (_, args) => _beaconCase.openForwarding(
          beaconId: InputFieldId.fromArgsNonNullable(args),
          userId: getCredentials(args).sub,
        ),
      );

  GraphQLObjectField<dynamic, dynamic> get beaconCancel => GraphQLObjectField(
    'beaconCancel',
    gqlTypeBeaconCancelResult.nonNullable(),
    arguments: [InputFieldId.field],
    resolve: (_, args) => _beaconCase
        .beaconCancel(
          beaconId: InputFieldId.fromArgsNonNullable(args),
          userId: getCredentials(args).sub,
        )
        .then(beaconCancelResultToGqlMap),
  );

  GraphQLObjectField<dynamic, dynamic> get create => GraphQLObjectField(
    'beaconCreate',
    gqlTypeBeacon.nonNullable(),
    arguments: [
      InputFieldBeaconTitle.field,
      InputFieldDescription.field,
      InputFieldCoordinates.field,
      InputFieldUpload.fieldImage,
      InputFieldContext.field,
      _startAt.fieldNullable,
      _endAt.fieldNullable,
      _deadlineDate.fieldNullable,
      _tags.fieldNullable,
      _needs.fieldNullable,
      _primaryNeedSlug.fieldNullable,
      ...InputBeaconHero.fields,
      _addressLabel.fieldNullable,
      _draft.fieldNullable,
      _isDiscoverable.fieldNullable,
      _kind.fieldNullable,
      _forwardPolicy.fieldNullable,
      _clientOpId.fieldNullable,
    ],
    resolve: (_, args) {
      final kindValue = _kind.fromArgs(args);
      final kind = kindValue == null
          ? BeaconKind.request
          : BeaconKind.fromValue(kindValue);
      final title = InputFieldBeaconTitle.fromArgs(args);
      if (title == null && kind != BeaconKind.post) {
        throw GraphQLException([
          GraphQLExceptionError(
            'Missing value for argument "title" of field "beaconCreate".',
          ),
        ]);
      }
      final forwardPolicyValue = _forwardPolicy.fromArgs(args);
      final timing = _readTiming(args);
      return _beaconCase
          .create(
            userId: getCredentials(args).sub,
            title: title ?? '',
            kind: kind,
            forwardPolicy: forwardPolicyValue == null
                ? BeaconForwardPolicyValue.open
                : BeaconForwardPolicyValue.fromValue(forwardPolicyValue),
            description: InputFieldDescription.fromArgs(args),
            coordinates: InputFieldCoordinates.fromArgs(args),
            imageBytes: InputFieldUpload.fromArgs(args),
            context: InputFieldContext.fromArgs(args),
            startAt: timing.startAt,
            endAt: timing.endAt,
            deadlineDate: timing.deadlineDate,
            tags: _tags.fromArgs(args),
            needs: _needs.fromArgs(args),
            primaryNeedSlug: _primaryNeedSlug.fromArgs(args),
            hero: InputBeaconHero.fromArgs(args),
            primaryNeedSlugProvided: args.containsKey('primaryNeedSlug'),
            draft: _draft.fromArgs(args) ?? false,
            addressLabel: _addressLabel.fromArgs(args),
            isDiscoverable: _isDiscoverable.fromArgs(args),
            clientOpId: _clientOpId.fromArgs(args),
          )
          .then((v) => v.asJson);
    },
  );

  GraphQLObjectField<dynamic, dynamic> get fork => GraphQLObjectField(
    'beaconFork',
    gqlTypeBeacon.nonNullable(),
    arguments: [
      InputFieldId.field,
      _copyPlan.fieldNullable,
      InputFieldPlanStepTimes.field,
      _factIds,
    ],
    resolve: (_, args) => _beaconCase
        .fork(
          sourceId: InputFieldId.fromArgsNonNullable(args),
          userId: getCredentials(args).sub,
          copyPlan: _copyPlan.fromArgs(args) ?? false,
          planStepTimes: InputFieldPlanStepTimes.fromArgs(args),
          factIds: _factIdsFromArgs(args),
        )
        .then((v) => v.asJson),
  );

  GraphQLObjectField<dynamic, dynamic> get update => GraphQLObjectField(
    'beaconUpdate',
    gqlTypeBeacon.nonNullable(),
    arguments: [
      InputFieldId.field,
      InputFieldBeaconTitle.fieldNonNullable,
      InputFieldDescription.field,
      InputFieldCoordinates.field,
      InputFieldContext.field,
      _startAt.fieldNullable,
      _endAt.fieldNullable,
      _deadlineDate.fieldNullable,
      _tags.fieldNullable,
      _needs.fieldNullable,
      _primaryNeedSlug.fieldNullable,
      ...InputBeaconHero.fields,
      _addressLabel.fieldNullable,
      _isDiscoverable.fieldNullable,
    ],
    resolve: (_, args) {
      final timing = _readTiming(args);
      return _beaconCase
          .update(
            userId: getCredentials(args).sub,
            beaconId: InputFieldId.fromArgsNonNullable(args),
            title: InputFieldBeaconTitle.fromArgsNonNullable(args),
            description: InputFieldDescription.fromArgs(args),
            coordinates: InputFieldCoordinates.fromArgs(args),
            context: InputFieldContext.fromArgs(args),
            startAt: timing.startAt,
            endAt: timing.endAt,
            deadlineDate: timing.deadlineDate,
            tags: _tags.fromArgs(args),
            needs: _needs.fromArgs(args),
            primaryNeedSlug: _primaryNeedSlug.fromArgs(args),
            hero: InputBeaconHero.fromArgs(args),
            primaryNeedSlugProvided: args.containsKey('primaryNeedSlug'),
            addressLabel: _addressLabel.fromArgs(args),
            isDiscoverable: _isDiscoverable.fromArgs(args),
            isDiscoverableProvided: _isDiscoverable.fromArgs(args) != null,
          )
          .then((v) => v.asJson);
    },
  );

  GraphQLObjectField<dynamic, dynamic> get updateDraft => GraphQLObjectField(
    'beaconUpdateDraft',
    gqlTypeBeacon.nonNullable(),
    arguments: [
      InputFieldId.field,
      InputFieldBeaconTitle.fieldNonNullable,
      InputFieldDescription.field,
      InputFieldCoordinates.field,
      InputFieldContext.field,
      _startAt.fieldNullable,
      _endAt.fieldNullable,
      _deadlineDate.fieldNullable,
      _tags.fieldNullable,
      _needs.fieldNullable,
      _primaryNeedSlug.fieldNullable,
      ...InputBeaconHero.fields,
      _addressLabel.fieldNullable,
      _isDiscoverable.fieldNullable,
    ],
    resolve: (_, args) {
      final timing = _readTiming(args);
      return _beaconCase
          .updateDraft(
            userId: getCredentials(args).sub,
            beaconId: InputFieldId.fromArgsNonNullable(args),
            title: InputFieldBeaconTitle.fromArgsNonNullable(args),
            description: InputFieldDescription.fromArgs(args),
            coordinates: InputFieldCoordinates.fromArgs(args),
            context: InputFieldContext.fromArgs(args),
            startAt: timing.startAt,
            endAt: timing.endAt,
            deadlineDate: timing.deadlineDate,
            tags: _tags.fromArgs(args),
            needs: _needs.fromArgs(args),
            primaryNeedSlug: _primaryNeedSlug.fromArgs(args),
            hero: InputBeaconHero.fromArgs(args),
            primaryNeedSlugProvided: args.containsKey('primaryNeedSlug'),
            addressLabel: _addressLabel.fromArgs(args),
            isDiscoverable: _isDiscoverable.fromArgs(args),
            isDiscoverableProvided: _isDiscoverable.fromArgs(args) != null,
          )
          .then((v) => v.asJson);
    },
  );

  GraphQLObjectField<dynamic, dynamic> get publish => GraphQLObjectField(
    'beaconPublish',
    gqlTypeBeacon.nonNullable(),
    arguments: [InputFieldId.field],
    resolve: (_, args) => _beaconCase
        .publishDraft(
          userId: getCredentials(args).sub,
          beaconId: InputFieldId.fromArgsNonNullable(args),
        )
        .then((v) => v.asJson),
  );

  GraphQLObjectField<dynamic, dynamic> get addImage => GraphQLObjectField(
    'beaconAddImage',
    gqlTypeBeaconImageAdded.nonNullable(),
    arguments: [
      InputFieldId.field,
      InputFieldUpload.fieldImage,
    ],
    resolve: (_, args) => _beaconCase
        .addImage(
          beaconId: InputFieldId.fromArgsNonNullable(args),
          userId: getCredentials(args).sub,
          imageBytes: InputFieldUpload.fromArgs(args)!,
        )
        .then(beaconImageAddedResultToGqlMap),
  );

  GraphQLObjectField<dynamic, dynamic> get stageImage => GraphQLObjectField(
    'beaconStageImage',
    gqlTypeBeaconImageStaged.nonNullable(),
    arguments: [
      InputFieldId.field,
      InputFieldUpload.fieldImage,
    ],
    resolve: (_, args) => _beaconCase
        .stageImage(
          beaconId: InputFieldId.fromArgsNonNullable(args),
          userId: getCredentials(args).sub,
          imageBytes: InputFieldUpload.fromArgs(args)!,
        )
        .then(beaconImageStagedResultToGqlMap),
  );

  GraphQLObjectField<dynamic, dynamic> get setMedia => GraphQLObjectField(
    'beaconSetMedia',
    gqlTypeBeacon.nonNullable(),
    arguments: [
      InputFieldId.field,
      InputFieldBeaconMedia.imageIds,
      InputFieldBeaconMedia.coverImageId,
      InputFieldBeaconMedia.coverThumbImageId,
      InputFieldBeaconMedia.coverSource,
    ],
    resolve: (_, args) => _beaconCase
        .setMedia(
          beaconId: InputFieldId.fromArgsNonNullable(args),
          userId: getCredentials(args).sub,
          imageIds: InputFieldBeaconMedia.imageIdsFromArgs(args),
          coverImageId: InputFieldBeaconMedia.coverImageIdFromArgs(args),
          coverThumbImageId: InputFieldBeaconMedia.coverThumbImageIdFromArgs(
            args,
          ),
          coverThumbImageIdPresent:
              InputFieldBeaconMedia.coverThumbImageIdPresent(args),
          coverSource: InputFieldBeaconMedia.coverSourceFromArgs(args),
        )
        .then((v) => v.asJson),
  );

  GraphQLObjectField<dynamic, dynamic> get removeImage => GraphQLObjectField(
    'beaconRemoveImage',
    graphQLBoolean.nonNullable(),
    arguments: [
      _beaconId.field,
      _imageId.field,
    ],
    resolve: (_, args) => _beaconCase.removeImage(
      beaconId: _beaconId.fromArgsNonNullable(args),
      imageId: _imageId.fromArgsNonNullable(args),
      userId: getCredentials(args).sub,
    ),
  );

  GraphQLObjectField<dynamic, dynamic> get reorderImages => GraphQLObjectField(
    'beaconReorderImages',
    graphQLBoolean.nonNullable(),
    arguments: [
      _beaconId.field,
      InputFieldImageIds.field,
    ],
    resolve: (_, args) => _beaconCase.reorderImages(
      beaconId: _beaconId.fromArgsNonNullable(args),
      userId: getCredentials(args).sub,
      imageIds: InputFieldImageIds.fromArgs(args),
    ),
  );
}
