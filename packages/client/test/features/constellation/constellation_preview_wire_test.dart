@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';

import 'package:tentura/design_system/components/server_image_provider.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_request_status_marker.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Иван');
const _authorId = 'Uauthor000001';
const _authorName = 'Анна Волкова';
const _postAuthorId = 'Uauthor000002';
const _postAuthorName = 'Борис Волков';
const _requestId = 'Brequest00001';
const _postId = 'Ppost00000001';
const _postExcerpt = 'Собрание во дворе';
const _longTitle =
    'Нужна помощь с переносом коробок и мебели из старого '
    'дома в новую квартиру на другом конце города';
const _locale = Locale('ru');
const _postThumb = ImageEntity(id: 'post-field-thumb', authorId: _postAuthorId);

Map<String, dynamic> _thumbWire(String id, String authorId, DateTime now) => {
  '__typename': 'v2_image',
  'id': id,
  'author_id': authorId,
  'hash': 'LEHV6nWB2yk8pyo0adR*.7kCMdnj',
  'height': 48,
  'width': 48,
  'created_at': now.toIso8601String(),
};

// Model the optional Post cover using the same thumbnail payload as a
// Request, but only return it if the actual Field operation asks for it.
Map<String, dynamic> _selectPostCover(String query, Map<String, dynamic> data) {
  SelectionSetNode? child(SelectionSetNode? parent, String name) => parent
      ?.selections
      .whereType<FieldNode>()
      .where((field) => field.name.value == name)
      .firstOrNull
      ?.selectionSet;
  final root = parseString(
    query,
  ).definitions.whereType<OperationDefinitionNode>().single.selectionSet;
  if (child(child(child(root, 'constellationField'), 'posts'), 'coverThumb') ==
      null) {
    final field = data['constellationField'] as Map<String, dynamic>;
    final posts = field['posts'] as List<Map<String, dynamic>>;
    for (final post in posts) {
      post.remove('coverThumb');
    }
  }
  return data;
}

Map<String, dynamic> _wireField({
  required bool postWithCover,
  required bool anchoredPost,
  int? pinnedBeaconKind = 1,
}) {
  final now = DateTime.now().toUtc();
  final wire = constellationFieldWire(
    now: now,
    viewerId: _viewer.id,
    phantoms: [],
    contacts: const {_authorId: _authorName, _postAuthorId: _postAuthorName},
    anchors: [
      if (anchoredPost)
        {
          'targetKind': 'BEACON',
          'targetId': _postId,
          'xUnits': 1.0,
          'yUnits': -1.0,
          'coordinateSpaceVersion': 1,
          'revision': '1',
          'placedAt': now.toIso8601String(),
        },
    ],
  );
  final field = wire['constellationField'] as Map<String, dynamic>;
  field['requests'] = [
    {
      '__typename': 'v2_ConstellationRequest',
      'id': _requestId,
      'authorId': _authorId,
      'title': _longTitle,
      'status': 0,
      'needs': <String>[],
      'startAt': null,
      'endAt': null,
      'deadlineDate': null,
      'lastActivityAt': now.toIso8601String(),
      'hasCoordinates': false,
      'isMine': false,
      'viewerHasActiveHelpOffer': false,
      'viewerIsRoomParticipant': false,
      'viewerHasForwardEdge': false,
      'helpOfferCount': 0,
      'coverSource': 0,
      'coverThumb': _thumbWire('covered-field-thumb', _authorId, now),
      'has_unread': false,
    },
  ];
  field['posts'] = [
    {
      '__typename': 'v2_ConstellationPost',
      'id': _postId,
      'authorId': _postAuthorId,
      'lastActivityAt': now.toIso8601String(),
      'expiresAt': null,
      'status': 0,
      'rootExcerpt': _postExcerpt,
      'isPinned': anchoredPost,
      'hiddenReachCount': 0,
      'coverThumb': postWithCover
          ? _thumbWire(_postThumb.id, _postAuthorId, now)
          : null,
      'has_unread': false,
    },
  ];
  if (anchoredPost) {
    final projection = field['anchorProjection'] as Map<String, dynamic>;
    // The generic pinned-beacon projection also carries this Post's identity.
    projection['pinnedRequests'] = [
      {
        ...(field['requests'] as List<Map<String, dynamic>>).single,
        'id': _postId,
        'authorId': _postAuthorId,
        'title': '',
        'kind': pinnedBeaconKind,
        'coverThumb': null,
      },
    ];
  }
  return wire;
}

void main() {
  for (final (post, postWithCover, anchoredPost, item) in const [
    (false, false, false, 'Request with a cover'),
    (true, false, false, 'Post without a cover'),
    (true, true, false, 'Post with a cover'),
    (true, true, true, 'anchored Post with a cover'),
  ]) {
    testWidgets(
      'a mapped Field $item opens an actionable preview on a 320 px phone',
      (tester) async {
        final sent = <WireSent>[];
        late ConstellationCubit cubit;
        await tester.runAsync(
          () => withRemoteWire(
            {
              'ConstellationFieldFetch': _wireField(
                postWithCover: postWithCover,
                anchoredPost: anchoredPost,
              ),
            },
            sent,
            (remote) async {
              final store = ConstellationStoreFixture(
                ConstellationRepository(remote),
                accountId: _viewer.id,
              );
              cubit = store.createCubit(viewer: _viewer);
              addTearDown(cubit.close);
              await store.ready();
              await cubit.load().timeout(const Duration(seconds: 15));
            },
            selectResponse: _selectPostCover,
          ),
        );
        expect(
          sent.map((request) => request.operationName),
          contains('ConstellationFieldFetch'),
        );
        await pumpConstellationBody(
          tester,
          cubit,
          size: const Size(320, 568),
          disableAnimations: true,
        );
        // Preview the item resolved by the loaded store, independent of
        // which nodes are currently inside the narrow graph viewport.
        final id = post ? _postId : _requestId;
        expect(post ? cubit.postById(id)?.id : cubit.requestById(id)?.id, id);
        cubit.selectRequest(id);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final sheet = find.byKey(
          Key('constellation.${post ? 'post' : 'request'}_preview'),
        );
        expect(sheet, findsOneWidget);
        Finder inPreview(Finder matching) =>
            find.descendant(of: sheet, matching: matching);
        final strings = lookupL10n(_locale);
        void expectThumbnail(ImageEntity thumb) {
          final photo = inPreview(find.byType(Image));
          expect(photo, findsOneWidget);
          final provider = tester.widget<Image>(photo).image;
          expect(
            provider is ResizeImage ? provider.imageProvider : provider,
            serverImageProvider(Beacon.empty.urlForImage(thumb)),
          );
        }

        if (!post) {
          final thumb = cubit.requestById(_requestId)!.coverThumb;
          expect(thumb?.id, 'covered-field-thumb');
          expect(inPreview(find.text(_longTitle)), findsOneWidget);
          expect(
            inPreview(find.byType(ConstellationRequestStatusMarker)),
            findsOneWidget,
          );
          expectThumbnail(thumb!);
          expect(
            inPreview(
              find.textContaining(
                RegExp(
                  '^${RegExp.escape(strings.constellationPreviewWhenTitle)}\$',
                  caseSensitive: false,
                ),
              ),
            ),
            findsNothing,
          );
          expect(
            inPreview(find.text('Не указано')),
            findsNothing,
          );
        } else {
          expect(inPreview(find.text(_postExcerpt)), findsOneWidget);
          if (postWithCover) {
            expectThumbnail(_postThumb);
          } else {
            expect(inPreview(find.byType(Image)), findsNothing);
            expect(inPreview(find.byType(TenturaPhoto)), findsNothing);
          }
        }
        final avatar = inPreview(find.byType(TenturaAvatar));
        expect(avatar.hitTestable(), findsOneWidget);
        expect(
          tester.widget<TenturaAvatar>(avatar).profile.id,
          post ? _postAuthorId : _authorId,
        );
        expect(
          tester.widget<TenturaAvatar>(avatar).profile.shownName,
          post ? _postAuthorName : _authorName,
        );
        expect(
          inPreview(
            find.text(
              post ? strings.constellationOpenPost : strings.openBeacon,
            ),
          ).hitTestable(),
          findsOneWidget,
        );
      },
    );
  }

  group('Field previews for anchored Posts', () {
    for (final (size, locale) in const [
      (Size(320, 568), Locale('ru')),
      (Size(375, 667), Locale('ru')),
      (Size(1280, 800), Locale('en')),
    ]) {
      testWidgets(
        'the selected pin shows Post copy and Open Post at '
        '${size.width.toInt()}×${size.height.toInt()} in ${locale.languageCode}',
        (tester) async {
          final sent = <WireSent>[];
          late ConstellationCubit cubit;
          await tester.runAsync(
            () => withRemoteWire(
              {
                // The generic pin record's kind is nullable; the typed Post
                // row still identifies the item and supplies its preview copy.
                'ConstellationFieldFetch': _wireField(
                  postWithCover: false,
                  anchoredPost: true,
                  pinnedBeaconKind: null,
                ),
              },
              sent,
              (remote) async {
                final store = ConstellationStoreFixture(
                  ConstellationRepository(remote),
                  accountId: _viewer.id,
                );
                cubit = store.createCubit(viewer: _viewer);
                addTearDown(cubit.close);
                await store.ready();
                await cubit.load().timeout(const Duration(seconds: 15));
              },
            ),
          );
          expect(
            sent.map((request) => request.operationName),
            contains('ConstellationFieldFetch'),
          );
          await pumpConstellationBody(
            tester,
            cubit,
            size: size,
            locale: locale,
            disableAnimations: true,
          );
          expect(
            cubit.isAnchored(ConstellationAnchorTarget.beacon(_postId)),
            isTrue,
          );
          expect(cubit.postById(_postId)?.rootExcerpt, _postExcerpt);

          final node = find.byKey(TestIds.key(TestIds.graphNode(_postId)));
          expect(node.hitTestable(), findsOneWidget);
          await tester.tap(node);
          await tester.pumpAndSettle();
          expect(cubit.state.selectedRequestId, _postId);
          expect(tester.takeException(), isNull);

          final strings = lookupL10n(locale);
          expect(
            find.widgetWithText(FilledButton, strings.openBeacon),
            findsNothing,
            reason: 'A selected Post must not offer Open Request.',
          );
          final preview = find.byKey(const Key('constellation.post_preview'));
          Finder inPreview(Finder matching) =>
              find.descendant(of: preview, matching: matching);
          expect(
            inPreview(find.text(strings.postCreateMenuPost)),
            findsOneWidget,
          );
          expect(inPreview(find.text(_postExcerpt)), findsOneWidget);
          expect(
            inPreview(
              find.widgetWithText(FilledButton, strings.constellationOpenPost),
            ).hitTestable(),
            findsOneWidget,
          );
        },
      );
    }
  });
}
