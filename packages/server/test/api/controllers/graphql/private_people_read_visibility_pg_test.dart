@Tags(['pg', 'repo-files'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io'
    show Directory, File, HttpServer, HttpStatus, InternetAddress, Platform;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:http/http.dart' as http;
// MultipartFile exposes the media type from http's dependency.
// ignore: depend_on_referenced_packages
import 'package:http_parser/http_parser.dart';
import 'package:image/image.dart' as image;
import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request, Response;
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/app/workers/task_worker.dart';
import 'package:tentura_server/data/service/email/file_sink_email_sender.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/hasura_pg_jwt_keys.dart';
import '../../../support/isolated_hasura_session.dart';
import '../../../support/pg_test_public_keys.dart';
import '../../../support/session_database_di_harness.dart';

const _origin = 'http://127.0.0.1:2080';
const _owner = 'U781a00000001';
const _viewer = 'U781b00000002';
const _requestId = 'B781a00000001';
const _ownerName = 'Riley Request Author';
const _viewerName = 'Casey Request Helper';
const _privateNames = ['Clover Private 731', 'Rowan Private 846'];
const _privateTag = 'PT781a000001';
const _privateTagName = 'Orchid Private Circle';
const _viewerTag = 'PT781b000002';
const _noteSearch = 'GardenLedger731';
const _entryNote = 'Seed order for GardenLedger731';
const _accountNote = 'Pickup schedule for GardenLedger731';
const _pendingForwardNote = 'Bring the blue watering can from Plot 43';
const _ownerAvatarPrefix = 'private/$_owner/';

// The inviter is the new account's only source of trust.
const _unlinkInvite = r'''
mutation Unlink($id: String!) {
  phantomUnmerge(phantomId: $id, confirmTrustLoss: true)
}
''';

final _phantomIdPattern = RegExp('PH[0-9a-f]{12}');

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_PRIVATE_PEOPLE_VISIBILITY_TEST_DB',
    defaultNamePrefix: 'tentura_test_private_people_visibility',
  );
  final skip = await pgSkipReason(target);
  final hasDocker =
      skip == null &&
      await IsolatedHasuraSession.isDockerAvailable(requiredForPg: false);
  final storage = _AvatarStorage();
  late (_Api, Connection) fixture;

  // The GraphQL schema retains its resolvers for the life of the isolate.
  setUpAll(() async {
    if (skip != null) return;
    fixture = await _startPrivacyApi(target, storage);
    final (api, writer) = fixture;
    if (hasDocker) {
      await _startPrivacyGraph(api, writer, target);
    }
  });

  Future<(_Api, Connection)> prepareFixture() async {
    final (_, writer) = fixture;
    await writer.execute(
      'TRUNCATE public."user", public.person_visible_set_cache CASCADE',
    );
    storage.objects.clear();
    return fixture;
  }

  test(
    'private notes and photos follow an invite signup and return on unlink',
    () async {
      final (api, writer) = await prepareFixture();
      await _seedSharedRequest(writer);
      const body = 'kiwi1354merge note';
      final person = await api.createPerson('Avery');
      final placeholder = {'phantomId': person};
      final jpeg = image.encodeJpg(image.Image(width: 8, height: 8));
      await api.saveNote(placeholder, body);
      await api.uploadAvatar(placeholder, jpeg);
      final key = storage.objects.keys.single;

      Future<Object?> note(String viewer, Map<String, Object?> subject) async =>
          (await api.query(viewer, _readNote, subject))['personNote'];

      Future<List<String>> avatarKeys(String subjectColumn, String id) async =>
          [
            for (final row in await writer.execute(
              Sql.named(
                'SELECT object_key FROM public.person_private_avatar '
                'WHERE owner_id = @owner AND $subjectColumn = @id',
              ),
              parameters: {'owner': _owner, 'id': id},
            ))
              row.single! as String,
          ];

      Future<String> signUp(String placeholderId) async {
        final invite = await api.ensureInvite(placeholderId);
        final signup = await getIt<CredentialAuthCase>().resolveOrCreate(
          type: CredentialType.emailOtp,
          identifier: 'join-$invite@example.test',
          displayName: 'New account',
          inviteId: invite,
        );
        expect(signup.isNewAccount, isTrue);
        return signup.accountId;
      }

      Future<void> runMerge(String placeholderId, String accountId) async {
        await getIt<PhantomMergeCase>().runDue(
          leaseOwner: 'signup-private-details-test',
          clock: DateTime.timestamp,
        );
        final merged = await writer.execute(
          Sql.named('SELECT merged_user_id FROM public.phantom WHERE id = @id'),
          parameters: {'id': placeholderId},
        );
        expect(merged.single.single, accountId);
      }

      Future<void> unlink(String placeholderId) async {
        final reply = await api.query(
          _owner,
          _unlinkInvite,
          {'id': placeholderId},
        );
        expect(reply['phantomUnmerge'], isTrue);
      }

      final savedBody = contains(containsPair('body', body));
      expect(await note(_owner, placeholder), savedBody);
      expect(await avatarKeys('subject_phantom_id', person), [key]);

      final accountId = await signUp(person);
      final account = {'userId': accountId};
      expect(await avatarKeys('subject_user_id', accountId), isEmpty);
      await runMerge(person, accountId);

      final initialNote = await api.query(_owner, r'''
query PersonNote($userId: String!) {
  personNote(subjectUserId: $userId) {
    __typename body subjectPhantomId phantomName
  }
}
''', account);
      final refreshedNote = await note(_owner, account);
      final mergedAvatar = await avatarKeys('subject_user_id', accountId);
      final ownerField = await api.query(_owner, _fullField);
      final ownerPeers = (ownerField['constellationField']! as Map)['peers'];
      final ownerDownload = await api.downloadAvatar(_owner, key);
      expect(ownerDownload.statusCode, HttpStatus.ok);
      final downloadedPhoto = await ownerDownload
          .read()
          .expand((chunk) => chunk)
          .toList();
      expect(downloadedPhoto, jpeg);
      for (final viewer in [accountId, _viewer]) {
        expect(await note(viewer, account), isNot(savedBody));
        final search = await api.query(viewer, _searchNotes, {'q': 'kiwi1354'});
        expect(search['personNoteSearch'], isEmpty);
        expect(
          (await api.query(viewer, _fullField)).wire,
          isNot(contains(key)),
        );
        final download = await api.downloadAvatar(viewer, key);
        expect(download.statusCode, HttpStatus.forbidden);
      }

      await unlink(person);
      expect(await note(_owner, placeholder), savedBody);
      expect(await note(_owner, account), isNot(savedBody));
      expect(await avatarKeys('subject_phantom_id', person), [key]);
      expect(await avatarKeys('subject_user_id', accountId), isEmpty);
      expect(
        {
          'account note after signup': initialNote['personNote'],
          'account note after refresh': refreshedNote,
          'account photo after signup': mergedAvatar,
          'account panel peers': ownerPeers,
        },
        {
          'account note after signup': savedBody,
          'account note after refresh': savedBody,
          'account photo after signup': [key],
          'account panel peers': contains(
            allOf(
              containsPair('id', accountId),
              containsPair('privateAvatarObjectKey', key),
            ),
          ),
        },
      );

      // The signup has committed before the merge job runs, so the owner can
      // save a different photo on the account while the job is queued.
      final otherPerson = await api.createPerson('Morgan');
      await api.uploadAvatar({'phantomId': otherPerson}, jpeg);
      final otherKey = (await avatarKeys(
        'subject_phantom_id',
        otherPerson,
      )).single;
      final otherAccount = await signUp(otherPerson);
      await api.uploadAvatar({'userId': otherAccount}, jpeg);
      final existingKey = (await avatarKeys(
        'subject_user_id',
        otherAccount,
      )).single;
      expect(existingKey, isNot(otherKey));
      await runMerge(otherPerson, otherAccount);
      expect(await avatarKeys('subject_user_id', otherAccount), [existingKey]);
      await unlink(otherPerson);
      expect(await avatarKeys('subject_user_id', otherAccount), [existingKey]);
      expect(await avatarKeys('subject_phantom_id', otherPerson), [otherKey]);

      if (Platform.environment['TENTURA_SIGNUP_PRIVATE_DETAILS_WIRE']
          case final path?) {
        final accountPeer = (ownerPeers! as List<Object?>)
            .cast<Map<String, Object?>>()
            .singleWhere((peer) => peer['id'] == accountId);
        await File(path).writeAsString(
          jsonEncode({
            'peer': accountPeer,
            'note': jsonDecode(initialNote.wire),
            'photo': base64Encode(downloadedPhoto),
          }),
        );
      }
    },
    skip: skip ?? false,
  );

  test(
    'email invite signup preserves the owner’s private note and photo',
    () async {
      final (api, writer) = await prepareFixture();
      await _seedSharedRequest(writer);
      await writer.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
VALUES ('$_requestId', '$_viewer', 1, 0, 3)
''');
      const body = 'kiwi1363 note';
      final person = await api.createPerson('Avery');
      final placeholder = {'phantomId': person};
      final jpeg = image.encodeJpg(image.Image(width: 8, height: 8));
      await api.saveNote(placeholder, body);
      await api.uploadAvatar(placeholder, jpeg);
      final key = storage.objects.keys.single;
      final invite = await api.ensureInvite(person);

      Future<Object?> note(String viewer, Map<String, Object?> subject) async =>
          (await api.query(viewer, _readAttributedNote, subject))['personNote'];

      Future<Result> avatarBindings() => writer.execute(
        Sql.named('''
SELECT subject_phantom_id, subject_user_id, object_key
FROM public.person_private_avatar WHERE owner_id = @owner
'''),
        parameters: {'owner': _owner},
      );

      final savedNote = contains(
        allOf(
          containsPair('body', body),
          containsPair('subjectPhantomId', person),
        ),
      );
      expect(await note(_owner, placeholder), savedNote);
      expect(await avatarBindings(), [
        [person, null, key],
      ]);

      await _startInviteMergeWorker(api.env);
      final listener = await Connection.open(
        api.env.pgEndpoint,
        settings: api.env.pgEndpointSettings,
      );
      addTearDown(listener.close);
      await listener.execute('LISTEN entity_changes');
      final merged = StreamIterator(
        listener.channels['entity_changes']
            .map((payload) => jsonDecode(payload) as Map<String, Object?>)
            .where(
              (event) => event['entity'] == 'phantom' && event['id'] == _owner,
            ),
      );
      addTearDown(merged.cancel);

      // LISTEN registers with Postgres, but StreamIterator only subscribes on
      // moveNext. The merge can commit before signup returns the access token.
      final mergeCompleted = merged.moveNext();
      final accountId = await api.signUpByEmail(invite);
      final account = {'userId': accountId};
      expect(await mergeCompleted.timeout(const Duration(seconds: 15)), isTrue);
      expect(
        await writer.execute(
          Sql.named('SELECT merged_user_id FROM public.phantom WHERE id = @id'),
          parameters: {'id': person},
        ),
        [
          [accountId],
        ],
      );

      final initialNote = await api.query(_owner, _readAttributedNote, account);
      expect(
        initialNote['personNote'],
        savedNote,
        reason: 'First merged note read',
      );
      expect(
        await note(_owner, account),
        initialNote['personNote'],
        reason: 'Fresh merged note read',
      );
      final field = await api.query(_owner, _fullField);
      final peers =
          (field['constellationField']! as Map<String, Object?>)['peers']!
              as List<Object?>;
      final accountPeer = peers.cast<Map<String, Object?>>().singleWhere(
        (peer) => peer['id'] == accountId,
      );
      expect(accountPeer, containsPair('hasPrivateAvatar', true));
      expect(accountPeer, containsPair('privateAvatarObjectKey', key));
      final ownerPhoto = await api.downloadAvatar(_owner, key);
      expect(ownerPhoto.statusCode, HttpStatus.ok);
      expect(await ownerPhoto.read().expand((chunk) => chunk).toList(), jpeg);
      for (final viewer in [accountId, _viewer]) {
        expect(
          (await api.query(viewer, _readAttributedNote, account)).wire,
          isNot(contains(body)),
        );
        final search = await api.query(viewer, _searchNotes, {'q': 'kiwi1363'});
        expect(search['personNoteSearch'], isEmpty);
        expect(
          (await api.query(viewer, _fullField)).wire,
          isNot(contains(key)),
        );
        expect(
          (await api.downloadAvatar(viewer, key)).statusCode,
          HttpStatus.forbidden,
        );
      }

      // Request membership keeps the account in the Field after unlink
      // removes the invite-created connection.
      await writer.execute(
        Sql.named('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
VALUES (@request, @account, 1, 0, 3)
'''),
        parameters: {'request': _requestId, 'account': accountId},
      );

      final unlink = await api.query(
        _owner,
        _unlinkInvite,
        {'id': person},
      );
      expect(unlink['phantomUnmerge'], isTrue);
      expect(await note(_owner, placeholder), savedNote);
      expect(
        (await api.query(_owner, _readAttributedNote, account)).wire,
        isNot(contains(body)),
      );
      expect(await avatarBindings(), [
        [person, null, key],
      ]);
      final unlinkedField = (await api.query(
        _owner,
        _fullField,
      ))['constellationField'];
      expect(
        unlinkedField,
        containsPair(
          'peers',
          contains(
            allOf(
              containsPair('id', accountId),
              containsPair('privateAvatarObjectKey', null),
            ),
          ),
        ),
      );
    },
    skip: skip ?? false,
  );

  group('Private Field entries on a shared Request', () {
    late _Api api;
    late List<String> privateIds;
    late String inviteCode;
    late _JsonReply previewBeforeForward;
    late Connection writer;
    late List<String> avatarKeys;
    final jpeg = image.encodeJpg(image.Image(width: 8, height: 8));

    void expectNoPrivateNotesOrAvatarKeys(String wire, {String? read}) {
      expect(
        wire,
        isNot(
          anyOf(
            contains(_entryNote),
            contains(_accountNote),
            contains(_pendingForwardNote),
            contains(_ownerAvatarPrefix),
            contains(Uri.encodeComponent(_ownerAvatarPrefix)),
          ),
        ),
        reason: read,
      );
    }

    void expectNoPrivateEntries(String wire) {
      // Search the entire body, including IDs embedded in URLs or text.
      expect(wire, isNot(matches(_phantomIdPattern)));
      for (final value in [...privateIds, ..._privateNames]) {
        expect(wire, isNot(contains(value)));
      }
    }

    setUpAll(() async {
      (api, writer) = await prepareFixture();
      await _seedSharedRequest(writer);
      privateIds = [
        for (final name in _privateNames) await api.createPerson(name),
      ];
      await _seedTags(writer, privateIds);
      inviteCode = await api.ensureInvite(privateIds.first);

      final entry = {'phantomId': privateIds.first};
      const account = {'userId': _viewer};
      for (final (subject, body) in [
        (entry, _entryNote),
        (account, _accountNote),
      ]) {
        await api.saveNote(subject, body);
        final note = await api.query(_owner, _readNote, subject);
        expect(note['personNote'], [containsPair('body', body)]);
        await api.uploadAvatar(subject, jpeg);
      }
      avatarKeys = storage.objects.keys.toList();
      expect(avatarKeys, hasLength(2));
      expect(avatarKeys, everyElement(startsWith(_ownerAvatarPrefix)));
      final ownerField = await api.query(_owner, _field);
      expect(
        (ownerField['constellationField']! as Map)['phantoms'],
        contains(
          allOf(
            containsPair('id', privateIds.first),
            containsPair('hasPrivateAvatar', true),
          ),
        ),
      );

      final forwarded = await api.query(
        _owner,
        r'''
mutation ForwardToHelper($request: String!, $helper: String!) {
  beaconForward(id: $request, recipientIds: [$helper]) { deliveredRecipientIds }
}
''',
        {'request': _requestId, 'helper': _viewer},
      );
      expect(
        forwarded['beaconForward'],
        containsPair('deliveredRecipientIds', [_viewer]),
      );

      previewBeforeForward = await api.preview(
        inviteCode,
        requestId: _requestId,
      );
      final saved = await api.query(
        _owner,
        r'''
mutation SaveInviteForward($request: String!, $person: String!, $note: String!) {
  beaconForwardToPhantom(beaconId: $request, phantomId: $person, note: $note)
}
''',
        {
          'request': _requestId,
          'person': privateIds.first,
          'note': _pendingForwardNote,
        },
      );
      expect(
        saved['beaconForwardToPhantom'],
        '/invite/$inviteCode?r=$_requestId',
      );
      final pending = await writer.execute(
        Sql.named('''
SELECT state, note FROM public.phantom_pending_forward
WHERE sender_id = @owner AND phantom_id = @person AND beacon_id = @request
'''),
        parameters: {
          'owner': _owner,
          'person': privateIds.first,
          'request': _requestId,
        },
      );
      expect(pending.map((row) => row.toList()), [
        ['pending', _pendingForwardNote],
      ]);

      await writer.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
VALUES ('$_requestId', '$_viewer', 6, 0, 3)
''');
    });

    test(
      'each account sees the shared Request and only its own entries',
      () async {
        final asOwner = await api.query(_owner, _field);
        final ownerField = asOwner['constellationField']! as Map;
        expect(ownerField['peers'], contains(containsPair('id', _viewer)));
        expect(
          ownerField['requests'],
          contains(containsPair('id', _requestId)),
        );
        expect(
          ownerField['phantoms'],
          unorderedEquals([
            for (final (index, id) in privateIds.indexed)
              allOf(
                containsPair('id', id),
                containsPair('displayName', _privateNames[index]),
                containsPair('ownTagIds', [_privateTag]),
                containsPair('hasPrivateAvatar', index == 0),
              ),
          ]),
        );

        final asViewer = await api.query(_viewer, _field);
        final viewerField = asViewer['constellationField']! as Map;
        expect(viewerField['peers'], contains(containsPair('id', _owner)));
        expect(
          viewerField['requests'],
          contains(containsPair('id', _requestId)),
        );
        expect(viewerField['phantoms'], isEmpty);
        expectNoPrivateEntries(asViewer.wire);
        expectNoPrivateNotesOrAvatarKeys(
          asViewer.wire,
          read: 'constellationField',
        );
      },
    );

    test('people tags show the viewer’s tags and members', () async {
      final asOwner = await api.query(_owner, _peopleTags, {'person': _viewer});
      expect(
        asOwner['personTagMemberships'],
        contains(
          allOf(
            containsPair('tagId', _privateTag),
            containsPair('personIds', unorderedEquals(privateIds)),
          ),
        ),
      );

      final asViewer = await api.query(_viewer, _peopleTags, {
        'person': _owner,
      });
      expect(asViewer['personTags'], contains(containsPair('id', _viewerTag)));
      expect(
        asViewer['personTagMemberships'],
        contains(
          allOf(
            containsPair('tagId', _viewerTag),
            containsPair('personIds', [_owner]),
          ),
        ),
      );
      expect(asViewer['personTagsOf'], containsPair('own', [_viewerTag]));
      expectNoPrivateEntries(asViewer.wire);
      expectNoPrivateNotesOrAvatarKeys(
        asViewer.wire,
        read: 'people tags and memberships',
      );
    });

    test(
      'forward candidates show the real contact on the shared Request',
      () async {
        final response = await api.query(
          _viewer,
          _forwardCandidates,
        );
        expect(
          response['forwardCandidates'],
          contains(
            allOf(
              containsPair('id', _owner),
              containsPair('displayName', _ownerName),
              containsPair(
                'forward_reach',
                containsPair('shared_request_id', _requestId),
              ),
            ),
          ),
        );
        expectNoPrivateEntries(response.wire);
        expectNoPrivateNotesOrAvatarKeys(
          response.wire,
          read: 'forwardCandidates',
        );
      },
    );

    test(
      'the Request’s forward graph and inbound sources show the real forward',
      () async {
        final response = await api.query(
          _viewer,
          _requestForwards,
          {'request': _requestId},
        );
        final graph = response['beaconForwardGraph']! as Map;
        expect(graph['beaconId'], _requestId);
        final edges = (graph['edges']! as List).cast<Map<String, Object?>>();
        expect(edges, [
          allOf(
            containsPair('senderId', _owner),
            containsPair('recipientId', _viewer),
            containsPair(
              'sender',
              {'userId': _owner, 'displayName': _ownerName},
            ),
            containsPair(
              'recipient',
              {'userId': _viewer, 'displayName': _viewerName},
            ),
          ),
        ]);
        expect(response['beaconEligibleInboundForwards'], [
          allOf(
            containsPair('edgeId', edges.single['id']),
            containsPair('senderId', _owner),
            containsPair('senderName', _ownerName),
          ),
        ]);
        expectNoPrivateEntries(response.wire);
        expectNoPrivateNotesOrAvatarKeys(
          response.wire,
          read: 'beaconForwardGraph and beaconEligibleInboundForwards',
        );
      },
    );

    test(
      'only the issuer sees the linked person when opening the invite code',
      () async {
        final asOwner = await api.query(_owner, _invitationDetails, {
          'code': inviteCode,
        });
        expect(
          asOwner['invitationById'],
          allOf(
            containsPair('id', inviteCode),
            containsPair('phantom_id', privateIds.first),
            containsPair('addressee_name', _privateNames.first),
          ),
        );

        final asViewer = await api.query(_viewer, _invitationDetails, {
          'code': inviteCode,
        });
        final invitation = asViewer['invitationById']! as Map;
        expect(invitation['id'], inviteCode);
        expect(invitation['issuer'], containsPair('id', _owner));
        expect(invitation['phantom_id'], isNull);
        expect(invitation['addressee_name'], isNull);
        expectNoPrivateEntries(asViewer.wire);
        expectNoPrivateNotesOrAvatarKeys(asViewer.wire, read: 'invitationById');
      },
    );

    for (final (description, hasForward, includeRequest) in [
      (
        'a bare Request hint grants no preview before a forward is saved',
        false,
        true,
      ),
      (
        'an invite preview without a Request hint protects the saved forward',
        true,
        false,
      ),
      (
        'a Request hint shows the saved Request and protects the invite recipient',
        true,
        true,
      ),
    ]) {
      test(
        description,
        () async {
          final preview = hasForward
              ? await api.preview(
                  inviteCode,
                  requestId: includeRequest ? _requestId : null,
                )
              : previewBeforeForward;
          expect(preview['codeStatus'], 'available');
          expect(preview['callerStatus'], 'existing-user');
          expect(preview['inviter'], {
            'id': _owner,
            'displayName': _ownerName,
            'image': null,
          });
          expect(
            preview['beacon'],
            hasForward && includeRequest
                ? containsPair('id', _requestId)
                : isNull,
          );
          expectNoPrivateEntries(preview.wire);
          expectNoPrivateNotesOrAvatarKeys(
            preview.wire,
            read: includeRequest
                ? 'invite preview with r'
                : 'invite preview without r',
          );
          expect(preview.wire, isNot(contains(_privateTag)));
          expect(preview.wire, isNot(contains(_privateTagName)));
        },
      );
    }

    test('the attention feed shows the real Request forward', () async {
      final response = await api.query(
        _viewer,
        _activity,
      );
      final feed = response['attentionFeed']! as Map;
      final page = feed['page']! as Map;
      expect(page['items'], contains(containsPair('beaconId', _requestId)));
      expectNoPrivateEntries(response.wire);
      expectNoPrivateNotesOrAvatarKeys(response.wire, read: 'attentionFeed');
    });

    for (final (centre, description) in [
      (_viewer, 'the viewer'),
      (_owner, 'the invite issuer'),
    ]) {
      test(
        'the graph centred on $description shows real trust edges',
        () async {
          final response = await api.graph(centre);
          expect(
            response['graph'],
            contains(
              allOf(
                containsPair('src', centre == _viewer ? _owner : _viewer),
                containsPair('dst', centre),
                containsPair(
                  'user',
                  allOf(
                    containsPair('id', centre),
                    containsPair(
                      'display_name',
                      centre == _viewer ? _viewerName : _ownerName,
                    ),
                  ),
                ),
              ),
            ),
          );
          expectNoPrivateEntries(response.wire);
          expectNoPrivateNotesOrAvatarKeys(
            response.wire,
            read: 'graph around $description',
          );
        },
        skip: hasDocker
            ? false
            : 'Docker required for the authenticated Hasura graph',
      );
    }

    test('Hasura tracks no view derived from private avatar storage', () async {
      final Object? document = jsonDecode(
        File('../../hasura/metadata.json').readAsStringSync(),
      );
      final sources = switch (document) {
        {'metadata': {'sources': final List<Object?> sources}} => sources,
        _ => throw const FormatException('Missing Hasura metadata sources'),
      };
      final tracked = <(String, String)>{};
      for (final source in sources) {
        final entries = switch (source) {
          {'tables': final List<Object?> tables} => tables,
          Map<String, Object?>() when source['tables'] == null =>
            const <Object?>[],
          _ => throw const FormatException('Invalid Hasura table list'),
        };
        for (final entry in entries) {
          tracked.add(switch (entry) {
            {
              'table': {
                'schema': final String schema,
                'name': final String name,
              },
            } =>
              (
                schema,
                name,
              ),
            _ => throw const FormatException('Invalid Hasura table entry'),
          });
        }
      }
      expect(tracked, contains(('public', 'user')));

      // PostgreSQL records dependencies even when views rename their output
      // columns, and the recursion follows views built on top of other views.
      final relations = await writer.execute('''
WITH RECURSIVE avatar_relations(oid) AS (
  VALUES ('public.person_private_avatar'::regclass::oid),
         ('public.private_object_gc'::regclass::oid)
  UNION
  SELECT rewrite.ev_class
  FROM avatar_relations AS source
  JOIN pg_depend AS dependency
    ON dependency.refclassid = 'pg_class'::regclass
    AND dependency.refobjid = source.oid
    AND dependency.classid = 'pg_rewrite'::regclass
  JOIN pg_rewrite AS rewrite ON rewrite.oid = dependency.objid
  JOIN pg_class AS view ON view.oid = rewrite.ev_class
  WHERE view.relkind IN ('v', 'm')
)
SELECT ns.nspname::text, relation.relname::text
FROM avatar_relations
JOIN pg_class AS relation USING (oid)
JOIN pg_namespace AS ns ON ns.oid = relation.relnamespace
''');
      final privateRelations = {
        for (final row in relations)
          switch (row) {
            [final String schema, final String name] => (schema, name),
            _ => throw const FormatException('Invalid PostgreSQL relation row'),
          },
      };
      expect(tracked.intersection(privateRelations), isEmpty);
    });

    test('the note subject cannot read the owner’s note about them', () async {
      final reply = await api.query(_viewer, _readNote, {'userId': _viewer});
      expect(reply['personNote'], isEmpty);
      expectNoPrivateNotesOrAvatarKeys(reply.wire);
    });

    test(
      'a contact cannot read notes on the owner’s private Field entry',
      () async {
        final wire = await api.post(_viewer, _readNote, {
          'phantomId': privateIds.first,
        });
        final reply = jsonDecode(wire) as Map<String, Object?>;
        expectNoPrivateNotesOrAvatarKeys(wire);
        expect(wire, isNot(contains(_privateNames.first)));

        if (reply['errors'] != null) {
          expect(
            reply['errors'],
            contains(
              containsPair(
                'extensions',
                containsPair('code', allOf(matches(r'^\d+$'), isNot('1000'))),
              ),
            ),
            reason: wire,
          );
          expect(
            (reply['data'] as Map?)?['personNote'],
            anyOf(isNull, isFalse),
          );
        } else {
          expect(
            reply['data'],
            containsPair(
              'personNote',
              anyOf(isNull, isFalse, equals(const [])),
            ),
            reason: wire,
          );
        }
      },
    );

    test(
      'contacts cannot find the owner’s notes by changing the query case',
      () async {
        final asOwner = await api.query(_owner, _searchNotes, {
          'q': _noteSearch,
        });
        expect(
          asOwner['personNoteSearch'],
          unorderedEquals([
            {'subjectUserId': _viewer, 'subjectPhantomId': null},
            {'subjectUserId': null, 'subjectPhantomId': privateIds.first},
          ]),
        );

        for (final q in [_noteSearch, _noteSearch.toUpperCase()]) {
          final asViewer = await api.query(_viewer, _searchNotes, {'q': q});
          expect(asViewer['personNoteSearch'], isEmpty, reason: q);
          expectNoPrivateEntries(asViewer.wire);
          expectNoPrivateNotesOrAvatarKeys(
            asViewer.wire,
            read: 'personNoteSearch',
          );
          expect(asViewer.wire, isNot(contains(_viewer)));
        }
      },
    );

    test('only the uploader can download either private avatar', () async {
      for (final key in avatarKeys) {
        final ownerDownload = await api.downloadAvatar(_owner, key);
        expect(ownerDownload.statusCode, HttpStatus.ok);
        expect(
          await ownerDownload.read().expand((chunk) => chunk).toList(),
          jpeg,
        );

        final viewerDownload = await api.downloadAvatar(_viewer, key);
        expect(viewerDownload.statusCode, HttpStatus.forbidden);
        expect(
          viewerDownload.headers['content-type'] ?? '',
          isNot(startsWith('image/')),
        );
        final deniedBytes = await viewerDownload
            .read()
            .expand((chunk) => chunk)
            .toList();
        expect(deniedBytes, isNot(equals(jpeg)));
        expect(
          deniedBytes.take(3).toList(),
          isNot(equals(jpeg.take(3).toList())),
        );
      }
    });

    for (final (caller, person, status) in [
      ('the owner', _owner, HttpStatus.ok),
      ('a denied viewer', _viewer, HttpStatus.forbidden),
    ]) {
      test(
        'avatar download logs hide the key for $caller when the parameter name has a UTF-8 BOM',
        () async {
          final key = avatarKeys.first;
          final requestLogs = <String>[];
          final response = await runZoned(
            () => api.downloadAvatar(
              person,
              key,
              queryName: '%EF%BB%BFobjectKey',
            ),
            zoneSpecification: ZoneSpecification(
              print: (_, _, _, line) => requestLogs.add(line),
            ),
          );
          expect(response.statusCode, status);
          final bytes = await response.read().expand((chunk) => chunk).toList();
          expect(
            bytes,
            status == HttpStatus.ok ? equals(jpeg) : isNot(equals(jpeg)),
          );

          final downloads = requestLogs.where(
            (line) => line.contains('/api/v2/private-avatars'),
          );
          expect(downloads, hasLength(1));
          expect(downloads.single, contains('[$status]'));
          expect(
            requestLogs.join('\n'),
            isNot(
              anyOf(contains(key), contains(Uri.encodeQueryComponent(key))),
            ),
          );
        },
      );
    }

    test(
      'saving, reading, searching and deleting notes keeps their text out of server logs',
      () async {
        const initial = 'PrivateLogNoteCreate731';
        const edited = 'PrivateLogNoteEdit846';
        const search = 'NoteEdit846';
        final subject = {'phantomId': privateIds.last};
        final records = <LogRecord>[];
        final requestLogs = <String>[];
        final previousLevel = Logger.root.level;
        Logger.root.level = Level.ALL;
        final subscription = Logger.root.onRecord.listen(records.add);
        addTearDown(() async {
          await subscription.cancel();
          Logger.root.level = previousLevel;
        });

        await runZoned(
          () async {
            await api.saveNote(subject, initial);
            await api.saveNote(subject, edited);
            final read = await api.query(_owner, _readNote, subject);
            expect(read['personNote'], [containsPair('body', edited)]);
            final hits = await api.query(_owner, _searchNotes, {'q': search});
            expect(hits['personNoteSearch'], [
              containsPair('subjectPhantomId', privateIds.last),
            ]);
            final deleted = await api.query(_owner, r'''
mutation personNoteDelete($phantomId: String!) {
  personNoteDelete(subjectPhantomId: $phantomId)
}
''', subject);
            expect(deleted['personNoteDelete'], isTrue);
          },
          zoneSpecification: ZoneSpecification(
            print: (_, _, _, line) => requestLogs.add(line),
          ),
        );

        expect(
          requestLogs.where((line) => line.contains('/api/v2/graphql')),
          hasLength(5),
        );
        final logText = [
          ...requestLogs,
          for (final record in records)
            '${record.loggerName}: ${record.message} ${record.error} ${record.stackTrace} ${record.object}',
        ].join('\n');
        expect(
          logText,
          isNot(anyOf(contains(initial), contains(edited), contains(search))),
        );
      },
    );

    test(
      'creating, renaming and inviting a private person keeps names out of server logs',
      () async {
        const initial = 'PrivateCreateMarker 287';
        const renamed = 'PrivateRenameMarker 942';
        final records = <LogRecord>[];
        final requestLogs = <String>[];
        final previousLevel = Logger.root.level;
        Logger.root.level = Level.ALL;
        final subscription = Logger.root.onRecord.listen(records.add);
        addTearDown(() async {
          await subscription.cancel();
          Logger.root.level = previousLevel;
        });

        await runZoned(
          () async {
            final person = await api.createPerson(initial);
            final updated = await api.query(
              _owner,
              r'''
mutation RenamePrivatePerson($id: String!, $name: String!) {
  phantomUpdate(id: $id, name: $name)
}
''',
              {'id': person, 'name': renamed},
            );
            expect(updated['phantomUpdate'], isTrue);
            final invite = await api.ensureInvite(person);
            final details = await api.query(
              _owner,
              r'''
query RenamedInvite($id: String!) {
  invitationById(id: $id) { phantom_id addressee_name }
}
''',
              {'id': invite},
            );
            expect(details['invitationById'], {
              'phantom_id': person,
              'addressee_name': renamed,
            });
          },
          zoneSpecification: ZoneSpecification(
            print: (_, _, _, line) => requestLogs.add(line),
          ),
        );

        expect(
          requestLogs.where((line) => line.contains('/api/v2/graphql')),
          hasLength(4),
        );
        final logText = [
          ...requestLogs,
          for (final record in records)
            '${record.loggerName}: ${record.message} ${record.error} ${record.stackTrace}',
        ].join('\n');
        expect(
          logText,
          allOf(isNot(contains(initial)), isNot(contains(renamed))),
        );
      },
    );
  }, skip: skip);

  _testSharedEntries(
    prepareFixture,
    storage,
    skip: skip,
    hasDocker: hasDocker,
  );
}

const _unconnectedViewer = 'U781c00000003';
const _otherOwner = 'U781d00000004';
const _entryName = 'Juniper Field Contact 372';
const _entryEmoji = '🪻';
const _entryEmail = 'juniper-372@example.test';
const _entryPhone = '+12025550183';
const _otherEntryName = 'Aster Field Contact 683';

void _testSharedEntries(
  Future<(_Api, Connection)> Function() prepareFixture,
  _AvatarStorage storage, {
  required String? skip,
  required bool hasDocker,
}) {
  group(
    'Privacy of shared Field entries',
    () {
      late _Api api;
      late Connection writer;
      late String entry;
      late String invite;
      late Map<String, Object?> tie;
      late String avatarKey;
      late Map<String, String> ownTags;
      final jpeg = image.encodeJpg(image.Image(width: 8, height: 8));

      Future<_JsonReply> field(String viewer) => api.query(viewer, _fullField);

      Future<_JsonReply> suggestedTies(String viewer) =>
          api.query(viewer, '{ phantomTies { id fromId toId kind } }');

      Matcher hasEntry(String id) => contains(containsPair('id', id));

      void expectHiddenEntry(String wire, String read) {
        expect(
          wire,
          isNot(contains(entry)),
          reason: '$read leaked the entry ID',
        );
        expect(
          wire,
          isNot(contains(_entryName)),
          reason: '$read leaked the entry name',
        );
        expect(wire, isNot(matches(_phantomIdPattern)), reason: read);
      }

      // A tie the viewer could suggest while entries were shared.
      Future<void> storeEarlierTie(String viewer) async {
        final savedTie = await _storeOwnerOnlyTie(
          writer,
          author: viewer,
          entry: entry,
        );
        addTearDown(() async {
          final deleted = await api.query(
            viewer,
            r'''
mutation DeleteSuggestedTie($id: String!) { phantomTieDelete(id: $id) }
''',
            {'id': savedTie},
          );
          expect(deleted['phantomTieDelete'], isTrue);
        });

        final before = await field(viewer);
        final snapshot = before['constellationField']! as Map;
        expect(snapshot['peers'], hasEntry(_owner));
        expect(snapshot['foreignPhantoms'], isEmpty);
        expect(snapshot['ties'], isEmpty);
        expectHiddenEntry(before.wire, 'constellationField');
        expect((await suggestedTies(viewer))['phantomTies'], isEmpty);
      }

      void expectNoPrivateFields(String wire, String read) {
        for (final (label, marker) in [
          ('note', _entryNote),
          ('avatar', avatarKey),
          ('encoded avatar', Uri.encodeComponent(avatarKey)),
          ('emoji', _entryEmoji),
          ('JSON-encoded emoji', r'\ud83e\udebb'),
          for (final tag in ownTags.entries) ...[
            ('tag identifier', tag.key),
            ('tag name', tag.value),
          ],
          ('email', _entryEmail),
          ('phone', _entryPhone),
        ]) {
          expect(wire, isNot(contains(marker)), reason: '$read leaked $label');
        }
      }

      Future<_JsonReply> contactCheck(String viewer) => api.query(
        viewer,
        r'''
mutation CheckSavedEmail($value: String!) {
  contactCheck(kind: "email", value: $value) { alreadyOnTentura }
}
''',
        {'value': _entryEmail},
      );

      void expectContactReply(_JsonReply reply, {required bool matched}) {
        expectHiddenEntry(reply.wire, 'contactCheck');
        expectNoPrivateFields(reply.wire, 'contactCheck');
        expect(reply['contactCheck'], {'alreadyOnTentura': matched});
      }

      Future<Map<String, String>> otherReads(
        String viewer, {
        bool blocked = false,
      }) async {
        final person = {'person': _owner};
        final tags = await api.query(viewer, _peopleTags, person);
        expect(tags['personTags'], isA<List<Object?>>());
        expect(tags['personTagMemberships'], isA<List<Object?>>());
        expect(tags['personTagsOf'], containsPair('own', isA<List<Object?>>()));
        if (viewer == _viewer && !blocked) {
          expect(tags['personTags'], contains(containsPair('id', _viewerTag)));
          expect(tags['personTagsOf'], containsPair('own', [_viewerTag]));
        }
        final candidates = await api.query(viewer, _forwardCandidates);
        expect(candidates['forwardCandidates'], isA<List<Object?>>());

        final forwards = await api.post(viewer, _requestForwards, {
          'request': _requestId,
        });
        final graphDenied = _expectForwardRead(
          forwards,
          allOf(
            containsPair(
              'beaconForwardGraph',
              containsPair('beaconId', _requestId),
            ),
            containsPair('beaconEligibleInboundForwards', isA<List<Object?>>()),
          ),
          allowDenied: blocked,
        );
        // A denied non-null graph nulls the entire GraphQL data object.
        // Read the inbound field on its own so its response is checked too.
        final inbound = graphDenied
            ? await api.post(viewer, _inboundForwards, {'request': _requestId})
            : null;
        if (inbound != null) {
          _expectForwardRead(
            inbound,
            containsPair(
              'beaconEligibleInboundForwards',
              anyOf(isNull, isA<List<Object?>>()),
            ),
            allowDenied: true,
          );
        }

        final invitation = await api.query(viewer, _invitationDetails, {
          'code': invite,
        });
        expect(invitation['invitationById'], containsPair('id', invite));

        final preview = await api.preview(invite, viewer: viewer);
        final requestPreview = await api.preview(
          invite,
          viewer: viewer,
          requestId: _requestId,
        );
        expect(preview['codeStatus'], 'available');
        expect(preview['callerStatus'], 'existing-user');
        expect(preview['beacon'], isNull);
        if (blocked) {
          expect(preview['inviter'], isNull);
          expect(preview['suggestedAction'], 'invalid');
          // A prior forward grants no Request excerpt in the blocked preview.
          expect(requestPreview._data, {
            'inviter': null,
            'codeStatus': 'blocked',
            'callerStatus': 'existing-user',
            'suggestedAction': 'blocked',
          });
        } else {
          expect(requestPreview['codeStatus'], 'available');
          expect(requestPreview['callerStatus'], 'existing-user');
          expect(requestPreview['beacon'], containsPair('id', _requestId));
        }

        final activity = await api.query(viewer, _activity);
        expect(
          activity['attentionFeed'],
          containsPair('page', containsPair('items', isA<List<Object?>>())),
        );
        if (!blocked) {
          final page = (activity['attentionFeed']! as Map)['page']! as Map;
          expect(page['items'], contains(containsPair('beaconId', _requestId)));
        }

        final graph = await api.graph(viewer, viewer: viewer);
        expect(graph['graph'], isA<List<Object?>>());
        if (!blocked) {
          expect(graph['graph'], contains(containsPair('dst', viewer)));
        }

        return {
          'people tags': tags.wire,
          'forwardCandidates': candidates.wire,
          'Request forwards': forwards,
          'inbound Request forwards': ?inbound,
          'invitationById': invitation.wire,
          'invite preview': preview.wire,
          'invite preview with r': requestPreview.wire,
          'attentionFeed': activity.wire,
          'graph()': graph.wire,
        };
      }

      Future<void> expectEntryHiddenFromOtherReads(
        String viewer, {
        bool blocked = false,
      }) async {
        final reads = await otherReads(viewer, blocked: blocked);
        for (final read in reads.entries) {
          expectHiddenEntry(read.value, read.key);
        }
        final list = await suggestedTies(viewer);
        expect(list['phantomTies'], isEmpty);
        expectHiddenEntry(list.wire, 'phantomTies');
      }

      setUpAll(() async {
        if (!hasDocker) {
          await IsolatedHasuraSession.isDockerAvailable();
        }
        (api, writer) = await prepareFixture();
        await _seedSharedRequest(writer);
        await _insertSharedPrivacyAccount(
          writer,
          id: _unconnectedViewer,
          name: 'Jordan Request Recipient',
          keyIndex: 1,
        );
        await writer.execute('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES ('$_owner', '$_unconnectedViewer', 1)
''');
        await writer.execute('''
INSERT INTO public.user_trust_edge (subject, object, trust_w, target_w)
VALUES ('$_owner', '$_unconnectedViewer', 1, 1)
ON CONFLICT (subject, object) DO NOTHING
''');
        await _cacheSharedPrivacyPeers(writer, _owner, [
          _viewer,
          _unconnectedViewer,
        ]);
        await _cacheSharedPrivacyPeers(writer, _viewer, [_owner]);
        await _cacheSharedPrivacyPeers(writer, _unconnectedViewer, []);

        final imported = await api.query(
          _owner,
          r'''
mutation SaveFieldContact($name: String!, $email: String!, $phone: String!) {
  phantomCreateBatch(
    rows: [{name: $name, emails: [$email], phones: [$phone]}]
    keepContacts: true
  ) {
    created { id }
    refused { rowIndex message }
  }
}
''',
          {'name': _entryName, 'email': _entryEmail, 'phone': _entryPhone},
        );
        final batch = imported['phantomCreateBatch']! as Map;
        expect(batch['refused'], isEmpty);
        expect(batch['created'], [
          containsPair('id', matches(_phantomIdPattern)),
        ]);
        entry = ((batch['created']! as List).single! as Map)['id']! as String;
        final contacts = await writer.executeWithOwnerScopes(
          [_owner],
          Sql.named('''
SELECT kind, match_hmac IS NOT NULL, value
FROM public.phantom_contact_point
WHERE phantom_id = @id
'''),
          parameters: {'id': entry},
        );
        expect(
          contacts.map((row) => row.toList()),
          unorderedEquals([
            ['email', true, _entryEmail],
            ['phone', false, _entryPhone],
          ]),
        );

        final edited = await api.query(
          _owner,
          r'''
mutation SetEntryEmoji($id: String!, $name: String!, $emoji: String!) {
  phantomUpdate(id: $id, name: $name, emoji: $emoji)
}
''',
          {'id': entry, 'name': _entryName, 'emoji': _entryEmoji},
        );
        expect(edited['phantomUpdate'], isTrue);
        await _seedTags(writer, [entry]);
        final subject = {'phantomId': entry};
        await api.saveNote(subject, _entryNote);
        final note = await api.query(_owner, _readNote, subject);
        expect(note['personNote'], [containsPair('body', _entryNote)]);
        await api.uploadAvatar(subject, jpeg);
        avatarKey = storage.objects.keys.single;
        invite = await api.ensureInvite(entry);
        final saved = await api.query(
          _owner,
          r'''
mutation SaveInviteForward($request: String!, $person: String!) {
  beaconForwardToPhantom(beaconId: $request, phantomId: $person)
}
''',
          {'request': _requestId, 'person': entry},
        );
        expect(
          saved['beaconForwardToPhantom'],
          '/invite/$invite?r=$_requestId',
        );

        final delivered = await api.query(
          _owner,
          r'''
mutation ShareRequest($request: String!, $recipients: [String!]!) {
  beaconForward(id: $request, recipientIds: $recipients) { deliveredRecipientIds }
}
''',
          {
            'request': _requestId,
            'recipients': [_viewer, _unconnectedViewer],
          },
        );
        expect(
          delivered['beaconForward'],
          containsPair(
            'deliveredRecipientIds',
            unorderedEquals([_viewer, _unconnectedViewer]),
          ),
        );
        tie = await _createSharedPrivacyTie(api, entry);

        final ownerField = (await field(_owner))['constellationField']! as Map;
        expect(ownerField['phantoms'], [
          allOf(
            containsPair('id', entry),
            containsPair('displayName', _entryName),
            containsPair('emoji', _entryEmoji),
            containsPair('ownTagIds', contains(_privateTag)),
            containsPair('privateAvatarObjectKey', avatarKey),
          ),
        ]);
        expect(ownerField['ties'], [tie]);
        final ownerTags = await api.query(_owner, _peopleTags, {
          'person': _viewer,
        });
        final ownTagIds =
            ((ownerField['phantoms']! as List).single! as Map)['ownTagIds']!
                as List;
        ownTags = {
          for (final tag
              in (ownerTags['personTags']! as List)
                  .cast<Map<String, Object?>>())
            if (ownTagIds.contains(tag['id']))
              tag['id']! as String: tag['name']! as String,
        };
        expect(ownTags, containsPair(_privateTag, _privateTagName));
        expect(ownTags.keys, unorderedEquals(ownTagIds));
      });

      test(
        'omits previously suggested ties when the viewer can see no owner',
        () async {
          await _cacheSharedPrivacyPeers(writer, _unconnectedViewer, [_owner]);
          addTearDown(
            () => _cacheSharedPrivacyPeers(writer, _unconnectedViewer, []),
          );
          await storeEarlierTie(_unconnectedViewer);

          await _cacheSharedPrivacyPeers(writer, _unconnectedViewer, []);
          expect(
            await _cachedSharedPrivacyPeers(writer, _unconnectedViewer),
            isEmpty,
          );
          final reply = await field(_unconnectedViewer);
          await expectEntryHiddenFromOtherReads(_unconnectedViewer);
          final contact = await contactCheck(_unconnectedViewer);

          final snapshot = reply['constellationField']! as Map;
          expect(snapshot['foreignPhantoms'], isEmpty);
          expectContactReply(contact, matched: false);
          expect(snapshot['ties'], isEmpty);
          expectHiddenEntry(reply.wire, 'constellationField');
        },
      );

      test(
        'a visible owner’s entry and tie appear in none of the viewer’s reads',
        () async {
          final reply = await field(_viewer);
          final reads = await otherReads(_viewer);
          final contact = await contactCheck(_viewer);
          final denied = await api.downloadAvatar(_viewer, avatarKey);
          final permitted = await api.downloadAvatar(_owner, avatarKey);

          final snapshot = reply['constellationField']! as Map;
          expect(snapshot['peers'], hasEntry(_owner));
          expect(snapshot['foreignPhantoms'], isEmpty);
          expect(snapshot['ties'], isEmpty);
          expectHiddenEntry(reply.wire, 'constellationField');
          expect(reply.wire, isNot(contains(tie['id']! as String)));
          expect(snapshot['phantoms'], isEmpty);
          expectNoPrivateFields(reply.wire, 'constellationField');
          await expectEntryHiddenFromOtherReads(_viewer);
          final ownerField = await field(_owner);
          final owned = ownerField['constellationField']! as Map;
          expect(owned['phantoms'], hasEntry(entry));
          expect(owned['ties'], contains(equals(tie)));
          for (final read in reads.entries) {
            expectNoPrivateFields(read.value, read.key);
          }
          expect(denied.statusCode, HttpStatus.forbidden);
          expect(
            await denied.read().expand((chunk) => chunk).toList(),
            isNot(equals(jpeg)),
          );
          expect(permitted.statusCode, HttpStatus.ok);
          expect(
            await permitted.read().expand((chunk) => chunk).toList(),
            jpeg,
          );
          expectContactReply(contact, matched: false);
        },
      );

      for (final (relationship, blocker, blocked) in [
        ('the viewer blocks the owner', _viewer, _owner),
        ('the owner blocks the viewer', _owner, _viewer),
      ]) {
        test(
          'omits previously suggested ties when $relationship even with a cached owner',
          () async {
            await storeEarlierTie(_viewer);
            final contactBeforeBlock = await contactCheck(_viewer);

            // Write the block without removing the preexisting visibility input.
            final parameters = {'blocker': blocker, 'blocked': blocked};
            await writer.executeWithOwnerScopes(
              [blocker],
              Sql.named('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@blocker, @blocked, @blocker)
'''),
              parameters: parameters,
            );
            addTearDown(
              () => writer.executeWithOwnerScopes(
                [blocker],
                Sql.named('''
DELETE FROM public.user_block
WHERE blocker_id = @blocker AND blocked_id = @blocked
'''),
                parameters: parameters,
              ),
            );
            await _cacheSharedPrivacyPeers(writer, _viewer, [_owner]);
            expect(await _cachedSharedPrivacyPeers(writer, _viewer), [_owner]);

            final reply = await field(_viewer);
            await expectEntryHiddenFromOtherReads(_viewer, blocked: true);
            expectContactReply(await contactCheck(_viewer), matched: false);
            final avatar = await api.downloadAvatar(_viewer, avatarKey);
            expect(avatar.statusCode, HttpStatus.forbidden);
            expectHiddenEntry(
              await avatar.readAsString(),
              'private avatar GET',
            );

            final snapshot = reply['constellationField']! as Map;
            expect(snapshot['foreignPhantoms'], isEmpty);
            expect(snapshot['ties'], isEmpty);
            expectHiddenEntry(reply.wire, 'constellationField');
            expectContactReply(contactBeforeBlock, matched: false);
          },
        );
      }

      test(
        'an owner’s earlier tie to a third person’s entry is shown to nobody',
        () async {
          await _insertSharedPrivacyAccount(
            writer,
            id: _otherOwner,
            name: 'Morgan Contact Owner',
            keyIndex: 2,
          );
          await _cacheSharedPrivacyPeers(writer, _owner, [
            _viewer,
            _unconnectedViewer,
            _otherOwner,
          ]);
          final other = await api.createPerson(
            _otherEntryName,
            owner: _otherOwner,
          );
          await _storeOwnerOnlyTie(writer, author: _owner, entry: other);
          final ownerReply = await field(_owner);
          final ownerField = ownerReply['constellationField']! as Map;
          expect(ownerField['peers'], hasEntry(_otherOwner));
          expect(ownerField['phantoms'], hasEntry(entry));
          expect(ownerField['foreignPhantoms'], isEmpty);
          expect(ownerField['ties'], [tie]);

          final reply = await field(_viewer);
          final snapshot = reply['constellationField']! as Map;
          expect(snapshot['peers'], hasEntry(_owner));
          expect(snapshot['foreignPhantoms'], isEmpty);
          expect(snapshot['ties'], isEmpty);
          for (final wire in [ownerReply.wire, reply.wire]) {
            expect(wire, isNot(contains(other)));
            expect(wire, isNot(contains(_otherEntryName)));
          }
        },
      );
    },
    skip:
        skip ??
        (hasDocker || isPgTestsRequired()
            ? null
            : 'Docker required for the authenticated Hasura reads'),
  );
}

bool _expectForwardRead(
  String wire,
  Matcher data, {
  required bool allowDenied,
}) {
  final payload = jsonDecode(wire) as Map<String, Object?>;
  if (allowDenied && payload['errors'] != null) {
    expect(
      payload['errors'],
      [
        containsPair(
          'extensions',
          containsPair(
            'code',
            '${const UnauthorizedException().code.codeNumber}',
          ),
        ),
      ],
      reason: wire,
    );
    expect(payload['data'], isNull, reason: wire);
    return true;
  }
  expect(payload['errors'], isNull, reason: wire);
  expect(payload['data'], data, reason: wire);
  return false;
}

Future<void> _insertSharedPrivacyAccount(
  Connection writer, {
  required String id,
  required String name,
  required int keyIndex,
}) => writer.execute(
  Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @name, @key)
'''),
  parameters: {
    'id': id,
    'name': name,
    'key': pgTestPublicKey('shared-field-privacy', keyIndex),
  },
);

Future<void> _cacheSharedPrivacyPeers(
  Connection writer,
  String viewer,
  List<String> peers,
) => writer.execute(
  Sql.named('''
INSERT INTO public.person_visible_set_cache
  (viewer_id, ctx, mr_epoch, trust_gen, peer_ids)
VALUES (
  @viewer, '',
  coalesce((SELECT epoch FROM public.mr_publish_epoch WHERE id = true), 0),
  (SELECT generation FROM public.visibility_trust_generation WHERE id = true),
  @peers::text[]
)
ON CONFLICT (viewer_id, ctx) DO UPDATE
SET mr_epoch = EXCLUDED.mr_epoch,
    trust_gen = EXCLUDED.trust_gen,
    peer_ids = EXCLUDED.peer_ids
'''),
  parameters: {
    'viewer': viewer,
    'peers': TypedValue(Type.textArray, peers),
  },
);

Future<List<Object?>> _cachedSharedPrivacyPeers(
  Connection writer,
  String viewer,
) async {
  final rows = await writer.execute(
    Sql.named("SELECT public.person_visible_peer_ids_tx(@viewer, '')"),
    parameters: {'viewer': viewer},
  );
  return rows.single.single! as List<Object?>;
}

Future<String> _storeOwnerOnlyTie(
  Connection writer, {
  required String author,
  required String entry,
}) async {
  final id = generateId('PTI');
  await writer.executeWithOwnerScopes(
    [author],
    Sql.named('''
INSERT INTO public.phantom_tie
  (id, author_id, from_user_id, to_phantom_id, kind)
VALUES (@id, @author, @author, @entry, 'know_each_other')
'''),
    parameters: {'id': id, 'author': author, 'entry': entry},
  );
  return id;
}

Future<Map<String, Object?>> _createSharedPrivacyTie(
  _Api api,
  String entry,
) async {
  const author = _owner;
  const kind = 'know_each_other';
  final reply = await api.query(
    author,
    r'''
mutation SuggestTie($from: String!, $to: String!, $kind: String!) {
  phantomTieCreate(fromId: $from, toId: $to, kind: $kind)
}
''',
    {'from': author, 'to': entry, 'kind': kind},
  );
  expect(reply['phantomTieCreate'], allOf(isA<String>(), isNotEmpty));
  return {
    'id': reply['phantomTieCreate'],
    'fromId': author,
    'toId': entry,
    'kind': kind,
  };
}

const _fullField = '''
query SharedFieldWithAllFields {
  constellationField(projection: FULL) {
    loadedAt context peersCapped requestsCapped directContactIds
    peers { ...Peer }
    edges { ...Edge }
    requests { ...Request }
    linkHints { phantomId userId }
    phantoms {
      id ownerId removalRequested removalRequests { askerId askerDisplayName }
      displayName emoji hasPrivateAvatar privateAvatarObjectKey ownTagIds
      pinState inviteState inviteCreatedAt createdAt
    }
    foreignPhantoms {
      id displayName attribution { visibleOwners { id displayName } otherOwnerCount }
    }
    ties { id fromId toId kind }
    posts {
      has_unread id authorId lastActivityAt expiresAt status rootExcerpt
      isPinned hiddenReachCount
    }
    memberWebs { beaconId personId state }
    anchorProjection {
      revision
      anchors { targetKind targetId xUnits yUnits coordinateSpaceVersion revision placedAt }
      pinnedPeers { ...Peer }
      pinnedRequests { ...Request }
      supportPeers { ...Peer }
      supportEdges { ...Edge }
      serverFilteredBeaconIds serverFilteredBeaconCount
    }
  }
}
fragment Peer on ConstellationPeer {
  id mergedPhantomId removalRequested hasPrivateAvatar privateAvatarObjectKey
  displayName handle image { ...Image } pinState visible contactOnly isNew presence
  temporaryBeaconId bondContexts { beaconId title }
}
fragment Edge on ConstellationEdge { src dst tier }
fragment Request on ConstellationRequest {
  has_unread id authorId title status lastActivityAt
  startAt endAt deadlineDate addressLabel hasCoordinates isMine
  viewerHasActiveHelpOffer viewerIsRoomParticipant viewerHasForwardEdge
  forwardedById forwardedByName helpOfferCount kind coverSource
  coverThumb { ...Image } coverImage { ...Image } pinState parentBeaconId
}
fragment Image on image { id hash height width author_id created_at }
''';

Future<(_Api, Connection)> _startPrivacyApi(
  DisposablePgTarget target,
  _AvatarStorage storage,
) async {
  final previousWarning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  addTearDown(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
  });
  final session = await setUpDisposablePgWriter(
    target: target,
    createPgmer2Extension: true,
  );
  final writer = session.writer;
  addTearDown(() => tearDownDisposablePgWriter(session: session));
  addTearDown(() async {
    getIt.skipDoubleRegistration = false;
    await getIt.reset();
  });

  final jwt = loadJwtKeysForHasuraPgTests();
  final db = target.databaseEnv;
  getIt.registerSingleton<RemoteStoragePort>(storage);
  final emailSink = await Directory.systemTemp.createTemp('invite-email-');
  addTearDown(() => emailSink.delete(recursive: true));
  final env = Env(
    environment: Environment.dev,
    serverUri: Uri.parse(_origin),
    publicOrigin: _origin,
    publicKey: jwt.publicKey,
    privateKey: jwt.privateKey,
    pgHost: db.pgHost,
    pgPort: db.pgPort,
    pgDatabase: db.pgDatabase,
    pgUsername: db.pgUsername,
    pgPassword: db.pgPassword,
    maxConnectionCount: 1,
    workersCount: 1,
    printEnv: false,
    isDebugModeOn: false,
    sentryDsn: '',
    contactMatchHmacKeys: '1:shared-field-privacy-test-key',
    emailDebugSinkDir: emailSink.path,
    taskOnEmptyDelay: const Duration(hours: 1),
  );
  await configureSessionDatabaseTestGraph(env);
  final handler = (await getIt.getAsync<RootRouter>()).routeHandler();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  shelf_io.serveRequests(server, handler);
  return (
    _Api(handler, Uri.parse('http://127.0.0.1:${server.port}'), env),
    writer,
  );
}

// Wait for the worker's LISTEN setup and disable periodic sweeps in this
// fixture, so the committed signup wake is what makes the worker run.
Future<void> _startInviteMergeWorker(Env env) async {
  final events = ReceivePort();
  final messages = StreamIterator<Object?>(events);
  final isolate = await Isolate.spawn(
    _serveInviteMergeWorker,
    (sendPort: events.sendPort, env: env),
    onError: events.sendPort,
    onExit: events.sendPort,
  );
  SendPort? stop;
  addTearDown(() async {
    try {
      if (stop case final port?) {
        port.send(null);
        expect(
          await messages.moveNext().timeout(const Duration(seconds: 15)),
          isTrue,
        );
        expect(messages.current, isNull);
      }
    } finally {
      isolate.kill();
      await messages.cancel();
      events.close();
    }
  });
  const limit = Duration(seconds: 15);
  expect(await messages.moveNext().timeout(limit), isTrue);
  final port = messages.current;
  if (port is! SendPort) fail('Merge worker failed to start: $port');
  expect(await messages.moveNext().timeout(limit), isTrue);
  expect(messages.current, 'worker-ready');
  stop = port;
}

Future<void> _serveInviteMergeWorker(({SendPort sendPort, Env env}) args) =>
    runZoned(
      () => serveTask(args),
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) {
          if (line.contains(' started at ')) args.sendPort.send('worker-ready');
        },
      ),
    );

Future<void> _startPrivacyGraph(
  _Api api,
  Connection writer,
  DisposablePgTarget target,
) async {
  await _seedMeritRankGraph(writer);
  final session = await IsolatedHasuraSession.start(
    databaseEnv: target.databaseEnv,
    jwtPublicPem: loadJwtKeysForHasuraPgTests().publicKey,
  );
  addTearDown(session.stop);
  await session.applyRepoMetadata();
  api.hasura = session;
}

const _peopleTags = r'''
query PeopleTags($person: String!) {
  personTags { id name }
  personTagMemberships { tagId personIds inherited { personId inviterId } }
  personTagsOf(personId: $person) { own auto { kind n direction } }
}
''';

const _forwardCandidates = '''
query RequestForwardCandidates {
  forwardCandidates(context: "") {
    id displayName
    forward_reach {
      via { id displayName }
      shared_request_id shared_request_title
    }
  }
}
''';

const _requestForwards = r'''
query RequestForwards($request: String!) {
  beaconForwardGraph(id: $request) {
    beaconId authorId viewerId helpOffererIds
    edges {
      id senderId recipientId
      sender { userId displayName }
      recipient { userId displayName }
    }
  }
  beaconEligibleInboundForwards(id: $request) { edgeId senderId senderName }
}
''';

const _inboundForwards = r'''
query InboundRequestForwards($request: String!) {
  beaconEligibleInboundForwards(id: $request) { edgeId senderId senderName }
}
''';

const _invitationDetails = r'''
query InvitationDetails($code: String!) {
  invitationById(id: $code) {
    id issuer_id invited_id beacon_id phantom_id addressee_name
    issuer { id displayName }
  }
}
''';

const _activity = '''
query SharedRequestActivity {
  attentionFeed(view: "all") {
    page {
      items {
        ...Receipt
        eventsPreview { ...Receipt }
      }
    }
  }
}
fragment Receipt on AttentionReceipt {
  id beaconId actorUserId beaconAuthorId beaconAuthorName
  title body targetEntityId presentationPayloadJson provenanceJson
}
''';

const _field = '''
query PrivatePeopleField {
  constellationField {
    phantoms { id displayName ownTagIds hasPrivateAvatar }
    linkHints { phantomId userId }
    peers { id displayName temporaryBeaconId }
    directContactIds
    requests { id authorId forwardedById forwardedByName }
    edges { src dst }
    memberWebs { beaconId personId }
    anchorProjection {
      anchors { targetId }
      pinnedPeers { id displayName }
      pinnedRequests { id authorId forwardedById forwardedByName }
      supportPeers { id displayName }
      supportEdges { src dst }
    }
  }
}
''';

const _readNote = r'''
query personNote($userId: String, $phantomId: String) {
  personNote(subjectUserId: $userId, subjectPhantomId: $phantomId) {
    body phantomName
  }
}
''';

const _readAttributedNote = r'''
query PrivateNoteWithAttribution($userId: String, $phantomId: String) {
  personNote(subjectUserId: $userId, subjectPhantomId: $phantomId) {
    body subjectPhantomId
  }
}
''';

const _searchNotes = r'''
query personNoteSearch($q: String!) {
  personNoteSearch(q: $q) { subjectUserId subjectPhantomId }
}
''';

Future<void> _seedSharedRequest(Connection writer) async {
  for (final (index, (id, name)) in [
    (_owner, _ownerName),
    (_viewer, _viewerName),
  ].indexed) {
    await writer.execute(
      Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @name, @key)
'''),
      parameters: {
        'id': id,
        'name': name,
        'key': pgTestPublicKey('private-field-entries', index + 1),
      },
    );
  }
  await writer.execute('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES ('$_owner', '$_viewer', 1), ('$_viewer', '$_owner', 1)
''');
  await writer.execute('''
INSERT INTO public.user_trust_edge (subject, object, trust_w, target_w)
VALUES ('$_owner', '$_viewer', 1, 1), ('$_viewer', '$_owner', 1, 1)
ON CONFLICT (subject, object) DO NOTHING
''');
  await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, is_discoverable, published_at)
VALUES ('$_requestId', '$_owner', 'Help with the garden', '', 0, 0, true, now())
''');
}

Future<void> _seedTags(Connection writer, List<String> privateIds) =>
    withPgOwnerScopes(writer, [_owner, _viewer], (tx) async {
      await tx.execute('''
INSERT INTO public.person_tag (id, owner_id, name, glyph, color, ord)
VALUES ('$_privateTag', '$_owner', '$_privateTagName', 'O', 0, 0),
       ('$_viewerTag', '$_viewer', 'Gardeners', 'G', 0, 0)
''');
      await tx.execute(
        Sql.named('''
INSERT INTO public.phantom_tag_member (tag_id, owner_id, phantom_id, source)
SELECT '$_privateTag', '$_owner', id, 0 FROM unnest(@ids::text[]) AS id
'''),
        parameters: {'ids': privateIds},
      );
      await tx.execute('''
INSERT INTO public.person_tag_member (tag_id, owner_id, person_id, source)
VALUES ('$_viewerTag', '$_viewer', '$_owner', 0)
''');
    });

// The extension normally fetches its graph from a shared MeritRank service.
// Supply its external snapshot from the fixture’s committed trust edges. The
// tracked graph function, Hasura permissions and user relationship run as-is.
Future<void> _seedMeritRankGraph(Connection writer) => writer.execute(r'''
CREATE OR REPLACE FUNCTION public.mr_graph(
  ego text, focus text, context text DEFAULT '',
  positive_only boolean DEFAULT false, index bigint DEFAULT 0, count bigint DEFAULT 16
) RETURNS TABLE (
  src text, dst text, weight double precision,
  score_value_of_dst double precision, score_value_of_ego double precision,
  score_cluster_of_dst integer, score_cluster_of_ego integer
) LANGUAGE sql STABLE AS $snapshot$
  SELECT e.subject, e.object, e.target_w,
         0::double precision, 0::double precision, 0::integer, 0::integer
  FROM public.user_trust_edge e
  WHERE e.target_w > 0 AND (e.subject = focus OR e.object = focus)
$snapshot$
''');

final class _Api {
  _Api(this._handler, this._uploadOrigin, this.env);

  final Handler _handler;
  final Uri _uploadOrigin;
  final Env env;
  late IsolatedHasuraSession hasura;
  final _signupTokens = <String, String>{};

  String _authorization(String person) =>
      'Bearer ${_signupTokens[person] ?? getIt<AuthCase>().issueAccessToken(person).rawToken}';

  Future<String> signUpByEmail(String invite) async {
    final email = 'join-$invite@example.test';
    final started = await _handler(
      Request(
        'POST',
        Uri.parse('$_origin/api/v2/auth/email/start'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'email': email, 'inviteCode': invite}),
      ),
    );
    expect(
      started.statusCode,
      HttpStatus.ok,
      reason: await started.readAsString(),
    );
    final fileName = FileSinkEmailSender.sanitizeEmailForFileName(
      email.toLowerCase(),
    );
    final delivery =
        jsonDecode(
              await File(
                '${env.emailDebugSinkDir}/$fileName.json',
              ).readAsString(),
            )
            as Map<String, Object?>;
    final verifyUrl = Uri.parse(delivery['verifyUrl']! as String);
    final token = verifyUrl.queryParameters['t'];
    if (token == null) {
      fail('The invite email did not contain a verification token.');
    }
    final verified = await _handler(
      Request(
        'POST',
        verifyUrl.replace(query: ''),
        headers: {'content-type': 'application/x-www-form-urlencoded'},
        body: 't=${Uri.encodeQueryComponent(token)}',
      ),
    );
    expect(
      verified.statusCode,
      HttpStatus.found,
      reason: await verified.readAsString(),
    );
    final landing = Uri.parse(verified.headers['location'] ?? '');
    expect(landing.path, '/invite/$invite');
    expect(landing.queryParameters, containsPair('new', '1'));
    final cookie = verified.headers['set-cookie']?.split(';').first;
    if (cookie == null) fail('Email verification did not establish a session.');
    final session = await _handler(
      Request(
        'POST',
        Uri.parse('$_origin/api/v2/session/access-token'),
        headers: {'cookie': cookie},
      ),
    );
    final sessionBody = await session.readAsString();
    expect(session.statusCode, HttpStatus.ok, reason: sessionBody);
    final account = jsonDecode(sessionBody) as Map<String, Object?>;
    final id = account['subject']! as String;
    _signupTokens[id] = account['access_token']! as String;
    return id;
  }

  Future<String> createPerson(String name, {String owner = _owner}) async {
    final data = await query(
      owner,
      r'mutation CreatePrivatePerson($name: String!) { phantomCreate(name: $name) }',
      {'name': name},
    );
    final id = data['phantomCreate'];
    expect(id, startsWith('PH'));
    return id! as String;
  }

  Future<String> ensureInvite(String id) async {
    final data = await query(
      _owner,
      r'mutation EnsurePrivateInvite($id: String!) { phantomInviteEnsure(id: $id) }',
      {'id': id},
    );
    final code = data['phantomInviteEnsure'];
    expect(code, allOf(isA<String>(), isNotEmpty));
    return code! as String;
  }

  Future<_JsonReply> preview(
    String code, {
    String? requestId,
    String viewer = _viewer,
  }) async {
    final uri = Uri.parse('$_origin/api/v2/invite/$code/preview');
    final response = await _handler(
      Request(
        'GET',
        requestId == null
            ? uri
            : uri.replace(queryParameters: {'r': requestId}),
        headers: {'authorization': _authorization(viewer)},
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return _JsonReply(body, jsonDecode(body) as Map<String, Object?>);
  }

  Future<void> saveNote(Map<String, Object?> subject, String body) async {
    final reply = await query(
      _owner,
      r'''
mutation personNoteUpsert($userId: String, $phantomId: String, $body: String!) {
  personNoteUpsert(subjectUserId: $userId, subjectPhantomId: $phantomId, body: $body)
}
''',
      {...subject, 'body': body},
    );
    expect(reply['personNoteUpsert'], isTrue);
  }

  Future<void> uploadAvatar(
    Map<String, Object?> subject,
    Uint8List jpeg,
  ) async {
    final multipart =
        http.MultipartRequest(
            'POST',
            _uploadOrigin.resolve('/api/v2/graphql'),
          )
          ..headers['authorization'] = _authorization(_owner)
          ..fields['operations'] = jsonEncode({
            'operationName': 'UploadAvatar',
            'query': r'''
mutation UploadAvatar($userId: String, $phantomId: String, $file: Upload) {
  personPrivateAvatarUpload(subjectUserId: $userId, subjectPhantomId: $phantomId, file: $file)
}
''',
            'variables': {
              ...subject,
              'file': {'filename': 'avatar.jpg', 'type': 'image/jpeg'},
            },
          })
          ..fields['map'] = jsonEncode({
            '0': ['variables.file'],
          })
          ..files.add(
            http.MultipartFile.fromBytes(
              '0',
              jpeg,
              filename: 'avatar.jpg',
              contentType: MediaType('image', 'jpeg'),
            ),
          );
    final response = await http.Response.fromStream(await multipart.send());
    expect(response.statusCode, 200, reason: response.body);
    final reply = _responseData(response.body);
    expect(reply['personPrivateAvatarUpload'], isTrue);
  }

  Future<Response> downloadAvatar(
    String person,
    String key, {
    String queryName = 'objectKey',
  }) async => _handler(
    Request(
      'GET',
      Uri.parse(
        '$_origin/api/v2/private-avatars',
      ).replace(query: '$queryName=${Uri.encodeQueryComponent(key)}'),
      headers: {'authorization': _authorization(person)},
    ),
  );

  Future<String> post(
    String person,
    String document,
    Map<String, Object?> variables,
  ) async {
    final response = await _handler(
      Request(
        'POST',
        Uri.parse('$_origin/api/v2/graphql'),
        headers: {
          'content-type': 'application/json',
          'authorization': _authorization(person),
        },
        body: jsonEncode({'query': document, 'variables': variables}),
      ),
    );
    final wire = await response.readAsString();
    expect(response.statusCode, 200, reason: wire);
    return wire;
  }

  Future<_JsonReply> query(
    String person,
    String document, [
    Map<String, Object?> variables = const {},
  ]) async => _responseData(await post(person, document, variables));

  Future<_JsonReply> graph(String centre, {String viewer = _viewer}) async {
    final response = await http.post(
      Uri.parse('${hasura.baseUrl}/v1/graphql'),
      headers: {
        'content-type': 'application/json',
        'authorization': _authorization(viewer),
      },
      body: jsonEncode({
        'query': r'''
query GraphAroundPerson($centre: String!) {
  graph(args: {focus: $centre, context: "", positive_only: true}) {
    src dst user { id display_name }
  }
}
''',
        'variables': {'centre': centre},
      }),
    );
    expect(response.statusCode, 200, reason: response.body);
    return _responseData(response.body);
  }

  _JsonReply _responseData(String body) {
    final payload = jsonDecode(body) as Map<String, Object?>;
    expect(payload['errors'], isNull, reason: body);
    final data = payload['data'];
    expect(data, isA<Map<String, Object?>>(), reason: body);
    return _JsonReply(body, data! as Map<String, Object?>);
  }
}

final class _JsonReply {
  const _JsonReply(this.wire, this._data);

  final String wire;
  final Map<String, Object?> _data;

  Object? operator [](String field) => _data[field];
}

// Keep the GraphQL, database and download paths real while replacing S3.
final class _AvatarStorage implements RemoteStoragePort {
  final objects = <String, Uint8List>{};

  @override
  Future<String> putObject(
    String path,
    Stream<Uint8List> bytes, {
    Map<String, String>? metadata,
  }) async {
    final buffer = BytesBuilder(copy: false);
    await bytes.forEach(buffer.add);
    objects[path] = buffer.takeBytes();
    return path;
  }

  @override
  Future<Uint8List> getObject(String path) async => objects[path]!;

  @override
  Future<void> removeObject(String path) async {
    objects.remove(path);
  }
}
