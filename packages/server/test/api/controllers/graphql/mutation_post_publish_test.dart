import 'dart:typed_data';

import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';
import 'package:mockito/mockito.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/mutation/mutation_beacon_room.dart';
import 'package:tentura_server/api/controllers/graphql/mutation/mutation_post.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/entity/post_publish_result.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';

class _FakePostCase extends Fake implements PostCase {
  final calls = <Map<String, Object?>>[];

  @override
  Future<PostPublishResult> publish({
    required String authorId,
    required String beaconId,
    required String body,
    required List<String> mentionUserIds,
    required List<int> mentionOffsets,
    required List<int> mentionLengths,
    required List<String> recipientIds,
    required Map<String, String> notes,
    List<String> phantomRecipientIds = const [],
    BeaconForwardPolicyValue? forwardPolicy,
    int? lifetimeHours,
  }) async {
    calls.add({
      'authorId': authorId,
      'beaconId': beaconId,
      'body': body,
      'mentionUserIds': mentionUserIds,
      'mentionOffsets': mentionOffsets,
      'mentionLengths': mentionLengths,
      'recipientIds': recipientIds,
      'phantomRecipientIds': phantomRecipientIds,
      'notes': notes,
      'forwardPolicy': forwardPolicy,
      'lifetimeHours': lifetimeHours,
    });
    return PostPublishResult(
      beaconId: beaconId,
      rootMessageId: 'Mroot00000001',
    );
  }

  @override
  Future<String> addDraftAttachment({
    required String authorId,
    required String beaconId,
    required Stream<Uint8List> bytes,
    String? filename,
    String? mimeType,
    Future<void> Function(String attachmentId)? beforeCommit,
  }) async {
    calls.add({
      'authorId': authorId,
      'beaconId': beaconId,
      'bytes': bytes,
      'filename': filename,
      'mimeType': mimeType,
    });
    return 'Adraft000001';
  }
}

class _UnusedRoomCase extends Fake implements BeaconRoomCase {}

const _document = r'''
mutation Publish(
  $id: String!
  $body: String!
  $mentionUserIds: [String!]
  $mentionOffsets: [Int!]
  $mentionLengths: [Int!]
  $recipientIds: [String!]!
  $notes: String
  $forwardPolicy: Int!
) {
  postPublish(
    id: $id
    body: $body
    mentionUserIds: $mentionUserIds
    mentionOffsets: $mentionOffsets
    mentionLengths: $mentionLengths
    recipientIds: $recipientIds
    notes: $notes
    forwardPolicy: $forwardPolicy
  ) {
    beaconId
    rootMessageId
    expiresAt
  }
}
''';

const _addDraftAttachment = r'''
mutation Add($beaconId: String!, $upload: Upload) {
  postDraftAttachmentAdd(beaconId: $beaconId, upload: $upload)
}
''';

const _documentWithLifetime = r'''
mutation Publish(
  $id: String!
  $body: String!
  $recipientIds: [String!]!
  $forwardPolicy: Int!
  $lifetimeHours: Int
) {
  postPublish(
    id: $id
    body: $body
    recipientIds: $recipientIds
    forwardPolicy: $forwardPolicy
    lifetimeHours: $lifetimeHours
  ) {
    beaconId
    rootMessageId
    expiresAt
  }
}
''';

void main() {
  late _FakePostCase postCase;
  late MutationPost mutation;
  late GraphQL graphQL;

  setUp(() {
    postCase = _FakePostCase();
    mutation = MutationPost(postCase: postCase);
    graphQL = GraphQL(
      GraphQLSchema(
        queryType: GraphQLObjectType('Query', 'Query root')
          ..fields.add(
            GraphQLObjectField(
              '_health',
              graphQLBoolean.nonNullable(),
              resolve: (_, __) => true,
            ),
          ),
        mutationType: GraphQLObjectType('Mutation', 'Mutation root')
          ..fields.addAll(mutation.all),
      ),
    );
  });

  group('postPublish mutation', () {
    test('declares the publish arguments and no upload', () {
      final field = mutation.all.singleWhere((f) => f.name == 'postPublish');
      final names = field.inputs.map((a) => a.name).toSet();
      expect(
        names,
        containsAll([
          'id',
          'body',
          'mentionUserIds',
          'mentionOffsets',
          'mentionLengths',
          'recipientIds',
          'notes',
          'forwardPolicy',
        ]),
      );
      expect(names, isNot(contains(InputFieldUpload.fieldNullable.name)));
    });

    test(
      'a draft attachment upload is declared like roomMessageCreate does',
      () {
        final room = MutationBeaconRoom(beaconRoomCase: _UnusedRoomCase());
        final expected = room.roomMessageCreate.inputs.singleWhere(
          (a) => a.name == InputFieldUpload.fieldNullable.name,
        );
        final actual = mutation.all
            .singleWhere((f) => f.name == 'postDraftAttachmentAdd')
            .inputs
            .singleWhere((a) => a.name == 'upload');
        expect(actual.type, same(expected.type));
        expect(
          actual.type,
          isNot(isA<GraphQLNonNullableType<dynamic, dynamic>>()),
        );
      },
    );

    test(
      'parses arguments, passes them to PostCase and returns the ids',
      () async {
        final result =
            await graphQL.parseAndExecute(
                  _document,
                  variableValues: {
                    'id': 'Bpost0000001',
                    'body': 'Hello @Ubob',
                    'mentionUserIds': ['Ubob000000001'],
                    'mentionOffsets': [6],
                    'mentionLengths': [4],
                    'recipientIds': ['Ubob000000001', 'Ucarol000001'],
                    'notes': '{"Ubob000000001":"for you","Ucarol000001":""}',
                    'forwardPolicy': 0,
                  },
                  globalVariables: {
                    kGlobalInputQueryJwt: const JwtEntity(
                      sub: 'Uauthor000001',
                    ),
                  },
                )
                as Map<String, dynamic>;

        expect(result['postPublish'], {
          'beaconId': 'Bpost0000001',
          'rootMessageId': 'Mroot00000001',
          'expiresAt': null,
        });
        expect(postCase.calls, hasLength(1));
        final call = postCase.calls.single;
        expect(call['authorId'], 'Uauthor000001');
        expect(call['beaconId'], 'Bpost0000001');
        expect(call['body'], 'Hello @Ubob');
        expect(call['mentionUserIds'], ['Ubob000000001']);
        expect(call['mentionOffsets'], [6]);
        expect(call['mentionLengths'], [4]);
        expect(call['recipientIds'], ['Ubob000000001', 'Ucarol000001']);
        expect(call['phantomRecipientIds'], isEmpty);
        expect(call['notes'], {
          'Ubob000000001': 'for you',
          'Ucarol000001': '',
        });
        expect(call['forwardPolicy'], BeaconForwardPolicyValue.closed);
      },
    );

    test(
      'a draft attachment upload reaches PostCase with its filename and '
      'mime type and returns the attachment id',
      () async {
        final bytes = Stream.value(Uint8List.fromList([1, 2, 3]));
        final result =
            await graphQL.parseAndExecute(
                  _addDraftAttachment,
                  variableValues: {
                    'beaconId': 'Bpost0000001',
                    'upload': {'filename': 'photo.jpg', 'type': 'image/jpeg'},
                  },
                  globalVariables: {
                    kGlobalInputQueryJwt: const JwtEntity(
                      sub: 'Uauthor000001',
                    ),
                    kGlobalInputQueryFile: bytes,
                  },
                )
                as Map<String, dynamic>;

        expect(result['postDraftAttachmentAdd'], 'Adraft000001');
        final call = postCase.calls.single;
        expect(call['authorId'], 'Uauthor000001');
        expect(call['beaconId'], 'Bpost0000001');
        expect(call['bytes'], same(bytes));
        expect(call['filename'], 'photo.jpg');
        expect(call['mimeType'], 'image/jpeg');
      },
    );

    test(
      'passes only the explicit phantom audience and defaults omission, null and empty to no phantoms',
      () async {
        const account = 'Ubob000000001';
        const phantom = 'PHsaved000001';
        final explicit = _document
            .replaceFirst(
              r'$notes: String',
              r'$notes: String $phantoms: [String!]',
            )
            .replaceFirst(
              r'notes: $notes',
              r'notes: $notes phantomRecipientIds: $phantoms',
            );
        for (final (label, document, value, expected)
            in <(String, String, Object?, List<String>)>[
              ('omitted', _document, null, []),
              ('null', explicit, null, []),
              ('empty', explicit, <String>[], []),
              ('addressed', explicit, [phantom], [phantom]),
            ]) {
          final result =
              await graphQL.parseAndExecute(
                    document,
                    variableValues: {
                      'id': 'Bpost0000001',
                      'body': 'Hello',
                      'recipientIds': [account],
                      'forwardPolicy': 0,
                      if (document == explicit) 'phantoms': value,
                    },
                    globalVariables: {
                      kGlobalInputQueryJwt: const JwtEntity(
                        sub: 'Uauthor000001',
                      ),
                    },
                  )
                  as Map<String, dynamic>;
          expect(
            result['postPublish'],
            containsPair('rootMessageId', 'Mroot00000001'),
            reason: label,
          );
          final call = postCase.calls.removeLast();
          expect(call['authorId'], 'Uauthor000001', reason: label);
          expect(call['recipientIds'], [account], reason: label);
          expect(call['phantomRecipientIds'], expected, reason: label);
          expect(postCase.calls, isEmpty, reason: label);
        }
      },
    );

    test('declares an optional lifetimeHours Int argument', () {
      final field = mutation.all.singleWhere((f) => f.name == 'postPublish');
      final lifetime = field.inputs.singleWhere(
        (a) => a.name == 'lifetimeHours',
      );
      expect(lifetime.type.toString(), 'Int');
    });

    test('passes the chosen lifetimeHours to PostCase', () async {
      await graphQL.parseAndExecute(
        _documentWithLifetime,
        variableValues: {
          'id': 'Bpost0000001',
          'body': 'Short-lived',
          'recipientIds': ['Ubob000000001'],
          'forwardPolicy': 0,
          'lifetimeHours': 6,
        },
        globalVariables: {
          kGlobalInputQueryJwt: const JwtEntity(sub: 'Uauthor000001'),
        },
      );

      expect(postCase.calls.single['lifetimeHours'], 6);
    });

    test('leaves the lifetime to the 72 hour default when lifetimeHours is '
        'not sent', () async {
      await graphQL.parseAndExecute(
        _document,
        variableValues: {
          'id': 'Bpost0000001',
          'body': 'Default lifetime',
          'recipientIds': ['Ubob000000001'],
          'forwardPolicy': 0,
        },
        globalVariables: {
          kGlobalInputQueryJwt: const JwtEntity(sub: 'Uauthor000001'),
        },
      );

      expect(postCase.calls.single['lifetimeHours'], anyOf(isNull, 72));
    });
  });
}
