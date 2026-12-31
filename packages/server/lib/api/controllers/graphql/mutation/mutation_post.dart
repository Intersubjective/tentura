import 'dart:convert' show json;

import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';

import '../custom_types.dart';
import '../gql_nodel_base.dart';
import '../input/_input_types.dart';

final class MutationPost extends GqlNodeBase {
  MutationPost({PostCase? postCase}) : _injectedPostCase = postCase;

  final PostCase? _injectedPostCase;

  /// Resolved lazily: the case is created asynchronously by DI.
  PostCase get _postCase => _injectedPostCase ?? GetIt.I<PostCase>();

  final _beaconId = InputFieldString(fieldName: 'id');

  final _body = InputFieldString(fieldName: 'body');

  static final _mentionUserIds = _optionalList('mentionUserIds', graphQLString);

  static final _mentionOffsets = _optionalList('mentionOffsets', graphQLInt);

  static final _mentionLengths = _optionalList('mentionLengths', graphQLInt);

  static final _phantomRecipientIds = _optionalList(
    'phantomRecipientIds',
    graphQLString,
  );

  static GraphQLFieldInput<List<T>?, List<T>?> _optionalList<T>(
    String name,
    GraphQLType<T, T> element,
  ) => GraphQLFieldInput(
    name,
    _NullTolerantListType<T>(element.nonNullable()),
    defaultsToNull: true,
  );

  static List<T> _listFromArgs<T>(
    GraphQLFieldInput<List<T>?, List<T>?> input,
    Map<String, dynamic> args,
  ) => List<T>.from(args[input.name] as List<dynamic>? ?? const <dynamic>[]);

  static final _notes = GraphQLFieldInput(
    'notes',
    _NullTolerantStringType(),
    defaultsToNull: true,
  );

  final _forwardPolicy = InputFieldInt(fieldName: 'forwardPolicy');

  final _lifetimeHours = InputFieldInt(fieldName: 'lifetimeHours');

  final _expiresAt = InputFieldDatetime(fieldName: 'expiresAt');

  final _draftBeaconId = InputFieldString(fieldName: 'beaconId');

  final _attachmentId = InputFieldString(fieldName: 'attachmentId');

  /// The multipart upload of a draft attachment (`filename`, `type`).
  static final _upload = GraphQLFieldInput(
    'upload',
    InputFieldUpload.type,
    defaultsToNull: true,
  );

  List<GraphQLObjectField<dynamic, dynamic>> get all => [
    postPublish,
    postUpdateDraft,
    postDraftAttachmentAdd,
    postDraftAttachmentRemove,
    postLeave,
    postReturn,
    postShorten,
    postClose,
  ];

  GraphQLObjectField<dynamic, dynamic> get postLeave => GraphQLObjectField(
    'postLeave',
    graphQLBoolean.nonNullable(),
    arguments: [_beaconId.field],
    resolve: (_, args) async {
      await _postCase.leave(
        userId: getCredentials(args).sub,
        beaconId: _beaconId.fromArgsNonNullable(args),
      );
      return true;
    },
  );

  GraphQLObjectField<dynamic, dynamic> get postShorten => GraphQLObjectField(
    'postShorten',
    graphQLBoolean.nonNullable(),
    arguments: [_beaconId.field, _expiresAt.field],
    resolve: (_, args) async {
      await _postCase.shorten(
        userId: getCredentials(args).sub,
        beaconId: _beaconId.fromArgsNonNullable(args),
        expiresAt: _expiresAt.fromArgsNonNullable(args),
      );
      return true;
    },
  );

  GraphQLObjectField<dynamic, dynamic> get postClose => GraphQLObjectField(
    'postClose',
    graphQLBoolean.nonNullable(),
    arguments: [_beaconId.field],
    resolve: (_, args) async {
      await _postCase.close(
        userId: getCredentials(args).sub,
        beaconId: _beaconId.fromArgsNonNullable(args),
      );
      return true;
    },
  );

  GraphQLObjectField<dynamic, dynamic> get postReturn => GraphQLObjectField(
    'postReturn',
    graphQLBoolean.nonNullable(),
    arguments: [_beaconId.field],
    resolve: (_, args) async {
      await _postCase.returnTo(
        userId: getCredentials(args).sub,
        beaconId: _beaconId.fromArgsNonNullable(args),
      );
      return true;
    },
  );

  GraphQLObjectField<dynamic, dynamic> get postPublish => GraphQLObjectField(
    'postPublish',
    gqlTypePostPublishResult.nonNullable(),
    arguments: [
      _beaconId.field,
      _body.field,
      _mentionUserIds,
      _mentionOffsets,
      _mentionLengths,
      InputFieldRecipientIds.field,
      _phantomRecipientIds,
      _notes,
      _forwardPolicy.fieldNullable,
      _lifetimeHours.fieldNullable,
    ],
    resolve: (_, args) async {
      final forwardPolicyValue = _forwardPolicy.fromArgs(args);
      final result = await _postCase.publish(
        authorId: getCredentials(args).sub,
        beaconId: _beaconId.fromArgsNonNullable(args),
        body: _body.fromArgs(args) ?? '',
        mentionUserIds: _listFromArgs(_mentionUserIds, args),
        mentionOffsets: _listFromArgs(_mentionOffsets, args),
        mentionLengths: _listFromArgs(_mentionLengths, args),
        recipientIds: InputFieldRecipientIds.fromArgs(args),
        phantomRecipientIds: _listFromArgs(_phantomRecipientIds, args),
        notes: switch (args[_notes.name] as String?) {
          final String s when s.isNotEmpty => Map<String, String>.from(
            (json.decode(s) as Map).map(
              (k, v) => MapEntry(k.toString(), v?.toString() ?? ''),
            ),
          ),
          _ => const {},
        },
        forwardPolicy: forwardPolicyValue == null
            ? null
            : BeaconForwardPolicyValue.fromValue(forwardPolicyValue),
        lifetimeHours: _lifetimeHours.fromArgs(args),
      );
      return {
        'beaconId': result.beaconId,
        'rootMessageId': result.rootMessageId,
        'expiresAt': result.expiresAt?.toUtc().toIso8601String(),
        'phantomHandoverLinks': [
          for (final entry in result.phantomInviteCodes.entries)
            {
              'phantomId': entry.key,
              'inviteUrl': Uri(
                pathSegments: ['', 'invite', entry.value],
              ).toString(),
            },
        ],
      };
    },
  );

  GraphQLObjectField<dynamic, dynamic> get postDraftAttachmentAdd =>
      GraphQLObjectField(
        'postDraftAttachmentAdd',
        graphQLString.nonNullable(),
        arguments: [_draftBeaconId.field, _upload],
        resolve: (_, args) async {
          final bytes = InputFieldUpload.fromArgs(args);
          if (bytes == null) {
            throw const BeaconCreateException(
              description: 'Attachment file is required',
            );
          }
          final meta = args[_upload.name];
          final rawName = meta is Map ? meta['filename'] : null;
          final rawType = meta is Map ? meta['type'] : null;
          return _postCase.addDraftAttachment(
            authorId: getCredentials(args).sub,
            beaconId: _draftBeaconId.fromArgsNonNullable(args),
            bytes: bytes,
            filename: rawName is String && rawName.trim().isNotEmpty
                ? rawName
                : null,
            mimeType: rawType is String && rawType.trim().isNotEmpty
                ? rawType
                : null,
          );
        },
      );

  GraphQLObjectField<dynamic, dynamic> get postDraftAttachmentRemove =>
      GraphQLObjectField(
        'postDraftAttachmentRemove',
        graphQLBoolean.nonNullable(),
        arguments: [_draftBeaconId.field, _attachmentId.field],
        resolve: (_, args) async {
          await _postCase.removeDraftAttachment(
            authorId: getCredentials(args).sub,
            beaconId: _draftBeaconId.fromArgsNonNullable(args),
            attachmentId: _attachmentId.fromArgsNonNullable(args),
          );
          return true;
        },
      );

  GraphQLObjectField<dynamic, dynamic> get postUpdateDraft =>
      GraphQLObjectField(
        'postUpdateDraft',
        gqlTypeBeacon.nonNullable(),
        arguments: [
          ...InputBeaconHero.fields,
          _beaconId.field,
          _body.field,
          _forwardPolicy.fieldNonNullable,
          _lifetimeHours.fieldNullable,
        ],
        resolve: (_, args) async {
          final response = <String, Object?>{};
          final id = await _postCase.updatePostDraft(
            hero: InputBeaconHero.fromArgs(args),
            onHeroSaved: (icon, color) {
              response['heroIconId'] = icon;
              response['heroColorId'] = color;
            },
            authorId: getCredentials(args).sub,
            beaconId: _beaconId.fromArgsNonNullable(args),
            body: _body.fromArgsNonNullable(args),
            forwardPolicy: BeaconForwardPolicyValue.fromValue(
              _forwardPolicy.fromArgsNonNullable(args),
            ),
            lifetimeHours: _lifetimeHours.fromArgs(args),
          );
          return {'id': id, ...response};
        },
      );
}

/// List input where an unset variable (`null`) deserializes to an empty list.
final class _NullTolerantListType<T> extends GraphQLListType<T, T> {
  _NullTolerantListType(super.ofType);

  @override
  ValidationResult<List<T>> validate(String key, dynamic input) =>
      super.validate(key, input as List<dynamic>? ?? const <dynamic>[]);

  @override
  List<T> deserialize(List<dynamic>? serialized) =>
      super.deserialize(serialized ?? const <dynamic>[]);

  @override
  GraphQLType<List<T>, List<T>> coerceToInputObject() => this;
}

/// String input where an unset variable (`null`) deserializes to `''`.
final class _NullTolerantStringType extends GraphQLStringType {
  @override
  ValidationResult<String> validate(String key, dynamic input) =>
      super.validate(key, input ?? '');

  @override
  String deserialize(String? serialized) => serialized ?? '';
}
