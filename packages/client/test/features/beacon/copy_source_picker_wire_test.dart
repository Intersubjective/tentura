import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'copy_source_picker_test_support.dart';

// Catch both scalar IDs and IDs carried inside GraphQL input lists/objects.
Iterable<String> _sourceIdsIn(Object? value, Set<String> sourceIds) sync* {
  if (value is String && sourceIds.contains(value)) {
    yield value;
  } else if (value is Iterable<Object?>) {
    for (final item in value) {
      yield* _sourceIdsIn(item, sourceIds);
    }
  } else if (value is Map<String, Object?>) {
    yield* _sourceIdsIn(value.values, sourceIds);
  }
}

// Give deferred frames and asynchronous HTTP continuations a chance to start
// any follow-up reads before taking the request-count snapshot.
Future<void> _settlePickerReads(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 15));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('a Post is listed and searchable by the tags typed in it', (
    tester,
  ) async {
    // The adaptive sheet sizes itself from MediaQuery's view dimensions.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1150);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final wire = PickerWire(
      posts: [
        postSource('Btagged00001', 'a <b>bold</b> word'),
        postSource('Bplain000001', 'Plain neighbour'),
      ],
    );
    await withPicker(tester, BeaconKind.post, wire, (host) async {
      await host.open();
      await waitForPicker(tester, find.text('Plain neighbour'));
      expect(find.text('a <b>bold</b> word'), findsOneWidget);

      await typePickerSearch(tester, '<b>');
      expect(find.text('a <b>bold</b> word'), findsOneWidget);
      expect(find.text('Plain neighbour'), findsNothing);
    });
  });

  testWidgets(
    'Requests are grouped once by ownership, draft and archive state',
    (tester) async {
      // The adaptive sheet sizes itself from MediaQuery's view dimensions.
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1000, 1150);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final offeredAndForwarded = requestSource(
        'Bboth0000001',
        'Both offered and forwarded',
        authored: false,
      );
      final archivedAndForwarded = requestSource(
        'Barch0000001',
        'Personally archived',
        authored: false,
      );
      final cancelled = requestSource(
        'Bcancel00001',
        'Cancelled by another author',
        authored: false,
        status: BeaconStatus.cancelled,
      );
      final wire = PickerWire(
        authored: [
          requestSource('Bactive00001', 'Owned and open'),
          requestSource(
            'Breview00001',
            'Wrapping up',
            status: BeaconStatus.reviewOpen,
          ),
          requestSource('Bdraft000001', '', status: BeaconStatus.draft),
          requestSource(
            'Bclose000001',
            'Closed by me',
            status: BeaconStatus.closed,
          ),
        ],
        offered: [
          requestSource('Boffer000001', 'Help offered', authored: false),
          offeredAndForwarded,
        ],
        forwarded: [
          requestSource('Bfwd00000001', 'Forwarded only', authored: false),
          offeredAndForwarded,
          archivedAndForwarded,
          cancelled,
        ],
        archived: [archivedAndForwarded],
      );
      await withPicker(tester, BeaconKind.request, wire, (host) async {
        await host.open();
        await waitForPicker(tester, find.text('Personally archived'));
        final strings = L10n.of(host.context)!;
        expectPickerGroups(tester, {
          'My active': ['Owned and open', 'Wrapping up'],
          'Drafts': [strings.beaconUntitled],
          'From others': [
            'Help offered',
            'Forwarded only',
            'Both offered and forwarded',
          ],
          'Archive': [
            'Personally archived',
            'Closed by me',
            'Cancelled by another author',
          ],
        });
        expect(
          wire.sent.map((r) => r.operationName),
          containsAll(['MyWorkInit', 'MyWorkArchived', 'InboxFetch']),
        );
      });
    },
  );

  testWidgets(
    'Posts are grouped once by authorship, draft, closure and expiry',
    (tester) async {
      // The adaptive sheet sizes itself from MediaQuery's view dimensions.
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1000, 1150);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final wire = PickerWire(
        posts: [
          postSource('Bactive00001', 'Published and live'),
          postSource('Bdraft000001', '', status: BeaconStatus.draft),
          postSource('Bother000001', 'From another author', authored: false),
          postSource(
            'Bclose000001',
            'Closed Post',
            status: BeaconStatus.closed,
          ),
          postSource(
            'Bexpire00001',
            'Expired by another author',
            authored: false,
            expired: true,
          ),
          postSource('Bexpiredmine', 'My expired Post', expired: true),
          postSource(
            'Bclosedother',
            'Closed by another author',
            authored: false,
            status: BeaconStatus.closed,
          ),
        ],
      );
      await withPicker(tester, BeaconKind.post, wire, (host) async {
        await host.open();
        await waitForPicker(tester, find.text('My expired Post'));
        expectPickerGroups(tester, {
          'My active': ['Published and live'],
          'Drafts': [L10n.of(host.context)!.postDraftUntitled],
          'From others': ['From another author'],
          'Archive': [
            'Closed Post',
            'Expired by another author',
            'My expired Post',
            'Closed by another author',
          ],
        });
        expect(wire.sent.map((r) => r.operationName), contains('MyPosts'));
        await typePickerSearch(tester, ' FROM ANOTHER ');
        expectPickerGroups(tester, {
          'From others': ['From another author'],
        });
        expect(find.text('Published and live'), findsNothing);
        expect(find.text('Expired by another author'), findsNothing);
        expect(find.text('My expired Post'), findsNothing);
        expect(find.text('Closed Post'), findsNothing);
        expect(find.text('Closed by another author'), findsNothing);

        // The Post author is present in MyPosts but not in its opening text.
        await typePickerSearch(tester, ' Анна ');
        expect(find.text(enNothingFound), findsOneWidget);
        expectPickerGroups(tester, {});
        expect(find.text('From another author'), findsNothing);
      });
    },
  );

  // MyWorkInit normally filters to Requests. Inject an authored Post there
  // as well as in archive and inbox to check the picker filters every list.
  // MyPosts is already Post-only (post_my_posts -> v2_PostSummary, which has
  // no kind field); supply the authored Request through MyWorkInit instead
  // of fabricating a Request encoded as an indistinguishable Post summary.
  PickerWire mixedKinds() => PickerWire(
    authored: [
      requestSource('Brequest0001', 'Readable Request'),
      requestSource('Bpost0000004', 'Authored Post', kind: BeaconKind.post),
    ],
    archived: [
      requestSource('Bpost0000001', 'Post from archive', kind: BeaconKind.post),
    ],
    forwarded: [
      requestSource(
        'Bpost0000002',
        'Post from inbox',
        authored: false,
        kind: BeaconKind.post,
      ),
      requestSource(
        'Bhidden00001',
        'Unreadable Request',
        authored: false,
        readable: false,
      ),
      requestSource(
        'Bdeleted0001',
        'Deleted Request',
        authored: false,
        status: BeaconStatus.deleted,
      ),
    ],
    posts: [postSource('Bpost0000003', 'Live Post')],
  );

  testWidgets(
    'the Request picker omits Posts and unreadable or deleted Requests',
    (tester) async {
      await withPicker(tester, BeaconKind.request, mixedKinds(), (host) async {
        await host.open();
        await waitForPicker(tester, find.text('Readable Request'));
        expectPickerGroups(tester, {
          'My active': ['Readable Request'],
        });
        for (final title in [
          'Authored Post',
          'Post from archive',
          'Post from inbox',
          'Live Post',
          'Unreadable Request',
          'Deleted Request',
        ]) {
          expect(find.text(title), findsNothing);
        }
      });
    },
  );

  testWidgets('the Post picker omits authored Requests', (tester) async {
    await withPicker(tester, BeaconKind.post, mixedKinds(), (host) async {
      await host.open();
      await waitForPicker(tester, find.text('Live Post'));
      expectPickerGroups(tester, {
        'My active': ['Live Post'],
      });
      expect(find.text('Readable Request'), findsNothing);
    });
  });

  for (final kind in BeaconKind.values) {
    testWidgets(
      'choosing a ${kind.name} from any group returns its id; dismissal returns null without writes',
      (tester) async {
        const titles = [
          'Published source',
          'Draft source',
          'Source from someone else',
          'Archived source',
        ];
        const ids = [
          'Bactive00001',
          'Bdraft000001',
          'Bother000001',
          'Barch0000001',
        ];
        final wire = switch (kind) {
          BeaconKind.request => PickerWire(
            authored: [
              requestSource(ids[0], titles[0]),
              requestSource(ids[1], titles[1], status: BeaconStatus.draft),
            ],
            forwarded: [requestSource(ids[2], titles[2], authored: false)],
            archived: [requestSource(ids[3], titles[3])],
          ),
          BeaconKind.post => PickerWire(
            posts: [
              postSource(ids[0], titles[0]),
              postSource(ids[1], titles[1], status: BeaconStatus.draft),
              postSource(ids[2], titles[2], authored: false),
              postSource(ids[3], titles[3], status: BeaconStatus.closed),
            ],
          ),
        };
        await withPicker(tester, kind, wire, (host) async {
          for (final (i, title) in titles.indexed) {
            final row = find.text(title);
            await host.open();
            await waitForPicker(tester, row);
            await tester.ensureVisible(row);
            await tester.tap(row);
            await tester.pumpAndSettle();
            expect(pickerOpenButton.hitTestable(), findsOneWidget);
            expect(row, findsNothing);
            expect(
              await host.result!.timeout(const Duration(seconds: 2)),
              ids[i],
            );
          }
          await host.open();
          await waitForPicker(tester, find.text(titles.first));
          await host.dismiss();
          expect(
            await host.result!.timeout(const Duration(seconds: 2)),
            isNull,
          );
          expect(find.text(titles.first), findsNothing);
          await _settlePickerReads(tester);
          expect(wire.documents, isNotEmpty);
          expect(
            wire.documents.where(
              RegExp(r'^\s*mutation\b', multiLine: true).hasMatch,
            ),
            isEmpty,
          );
        });
      },
    );
  }

  for (final kind in BeaconKind.values) {
    testWidgets(
      '${kind.name} source loading does not read each row and search stays local',
      (tester) async {
        Future<int> graphQlReads(int size) async {
          final ids = {
            for (var i = 0; i < size; i++)
              'Bsource${i.toString().padLeft(5, '0')}',
          };
          final rows = [
            for (final (i, id) in ids.indexed)
              if (kind == BeaconKind.request)
                requestSource(id, 'Available source $i', authored: i == 0)
              else
                postSource(id, 'Available source $i'),
          ];
          final wire = kind == BeaconKind.request
              ? PickerWire(
                  authored: [rows.first],
                  forwarded: rows.skip(1).toList(),
                )
              : PickerWire(posts: rows);
          var openingCount = 0;
          await withPicker(tester, kind, wire, (host) async {
            await host.open();
            await waitForPicker(tester, find.text('Available source 0'));
            await _settlePickerReads(tester);
            openingCount = wire.sent.length;
            expect(openingCount, greaterThan(0));
            expect(
              wire.sent.where(
                (r) => _sourceIdsIn(r.variables, ids).toSet().length == 1,
              ),
              isEmpty,
              reason: 'Opening the picker must not query an individual source',
            );
            final last = 'Available source ${size - 1}';
            await typePickerSearch(tester, last.toUpperCase());
            expect(find.text(last), findsOneWidget);
            expect(find.text('Available source 0'), findsNothing);
            await _settlePickerReads(tester);
            expect(wire.sent, hasLength(openingCount));
          });
          return openingCount;
        }

        final smallCatalogReads = await graphQlReads(3);
        expect(await graphQlReads(30), smallCatalogReads);
      },
    );
  }
}
