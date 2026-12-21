import 'dart:async';
import 'dart:convert';

import 'package:ferry/ferry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/data/repository/attention_repository.dart';
import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_link_notices.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/attention_case_factory.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/test_realtime_sync.dart';

const _destination = AttentionFeedDestinationId.fieldPersonLinks;
const _surface = AttentionSurface.fieldPersonLinksWire;
const _owner = 'Uviewer000001';
const _phantom = 'PHperson00001';
const _merge = 'PMmerge000001';
const _privateName = 'Morgan';
const _accountName = 'Morgan Lee';

void main() {
  testWidgets(
    'the open Field shows each linked account on the next frame once',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final server = _AttentionResponses();
      final sync = buildTestRealtimeSync();
      final attention = buildAttentionCase(
        repository: AttentionRepository(server),
        accounts: _OwnerAccount(),
        realtimeSyncCase: sync.case_,
      );
      GetIt.I.registerSingleton<AttentionCase>(attention);
      addTearDown(() => GetIt.I.unregister<AttentionCase>());
      final field = ConstellationField(
        loadedAt: DateTime.utc(2026),
        context: '',
      );
      final store = ConstellationStoreFixture(
        _FieldRepository(field),
        accountId: _owner,
      );
      final cubit = ConstellationCubit(
        case_: store.store,
        viewer: const Profile(id: _owner, displayName: 'Owner'),
        loadOnCreate: false,
      );
      final messenger = GlobalKey<ScaffoldMessengerState>();
      final snack = find.byType(SnackBar);

      try {
        await tester.pumpWidget(
          MaterialApp(
            scaffoldMessengerKey: messenger,
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Scaffold(
              body: ConstellationLinkNotices(
                cubit: cubit,
                field: field,
                maxHeight: 200,
              ),
            ),
          ),
        );
        await tester.pump();
        expect(server.fieldReads, greaterThan(0));
        expect(snack, findsNothing);

        Future<void> deliver(String receiptId) async {
          server.receiptId = receiptId;
          sync.port.emitChange(
            const RealtimeEntityChange(
              kind: RealtimeEntityKind.notification,
              aggregateId: _owner,
              operation: RealtimeOperation.update,
              source: RealtimeChangeSource.serverInvalidation,
            ),
          );
          // Drain transport and session microtasks without advancing a frame.
          await tester.idle();
          final receipts = attention
              .feedSession(_destination)
              .pages[AttentionView.all]
              ?.items;
          expect(receipts?.map((row) => row.id), [receiptId]);
          expect(receipts?.single.personLinkNotice, isNotNull);
        }

        await deliver('Nfirst0000001');
        await tester.pump();
        final shownNextFrame = snack.evaluate().length;

        // A later frame lets the current implementation display the first
        // snackbar, so the duplicate check runs even on the failing baseline.
        await tester.pump(const Duration(milliseconds: 300));
        expect(snack, findsOneWidget);
        final namedNotice = find
            .descendant(
              of: snack,
              matching: find.textContaining(
                RegExp('Morgan[”"»]? is now [“"«]?Morgan Lee'),
                findRichText: true,
              ),
            )
            .evaluate()
            .length;
        messenger.currentState!.removeCurrentSnackBar();
        await tester.pump();
        await deliver('Nreplay000001');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          snack,
          findsNothing,
          reason: 'the replay carries the same merge ID',
        );
        expect(
          shownNextFrame,
          1,
          reason:
              'the snack must be present at the first frame after feed delivery',
        );
        expect(
          namedNotice,
          1,
          reason:
              'the notice names both the private entry and the linked account',
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        unawaited(attention.dispose().whenComplete(sync.port.dispose));
        await cubit.close();
      }
    },
    timeout: const Timeout(Duration(seconds: 12)),
  );
}

final class _OwnerAccount implements AttentionAccountPort {
  @override
  Stream<String> get currentAccountChanges => Stream.value(_owner);
}

final class _FieldRepository implements ConstellationRepositoryPort {
  const _FieldRepository(this.field);

  final ConstellationField field;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async => field;
}

final class _AttentionResponses implements RemoteRequestClient {
  String? receiptId;
  int fieldReads = 0;

  @override
  Stream<OperationResponse<TData, TVars>> request<TData, TVars>(
    OperationRequest<TData, TVars> request, [
    Stream<OperationResponse<TData, TVars>> Function(
      OperationRequest<TData, TVars>,
    )?
    forward,
  ]) => Stream.value(
    OperationResponse(
      operationRequest: request,
      dataSource: DataSource.Link,
      data: request.parseData(
        _response(
          request.operation.operationName!,
          request.varsToJson(),
        ),
      ),
    ),
  );

  Map<String, dynamic> _response(
    String operationName,
    Map<String, dynamic> vars,
  ) {
    switch (operationName) {
      case 'AttentionSurfaceSummary':
        return {
          '__typename': 'query_root',
          'attentionSurfaceSummary': {
            '__typename': 'v2_AttentionSurfaceSummary',
            'myDeskDot': false,
            'myDeskCount': 0,
            'forYouDot': false,
            'forYouSweepEligible': false,
            'forYouReceiptSweepEligible': false,
          },
        };
      case 'AttentionMarkSeen':
        return {'__typename': 'mutation_root', 'attentionMarkSeen': 1};
      case 'AttentionFeed':
        final isField = vars['surface'] == _surface;
        if (isField) fieldReads++;
        final id = isField ? receiptId : null;
        return {
          '__typename': 'query_root',
          'attentionFeed': {
            '__typename': 'v2_AttentionFeed',
            'summary': {
              '__typename': 'v2_AttentionSummary',
              'unreadTotal': id == null ? 0 : 1,
              'needsYouTotal': 0,
            },
            'page': {
              '__typename': 'v2_AttentionPage',
              'nextCursor': null,
              'items': [if (id != null) _receipt(id)],
            },
          },
        };
      default:
        throw StateError('Unexpected operation: $operationName');
    }
  }

  Map<String, dynamic> _receipt(String id) => {
    '__typename': 'v2_AttentionReceipt',
    'id': id,
    'category': 'connections',
    'kind': 'coordinationChanged',
    'priority': 'normal',
    'title': '',
    'body': '',
    'actionUrl': '/#/',
    'createdAt': '2026-11-01T08:00:00.000Z',
    'collapsedCount': 1,
    'actorUserId': _owner,
    'sourceEventKey': 'phantomMerged:$_merge',
    'destinationKind': 'safe_terminal',
    'targetEntityId': _phantom,
    'presentationKey': 'person_link_merged',
    'presentationPayloadJson': jsonEncode({
      'targetEntityId': _phantom,
      'mergeId': _merge,
      'displayName': _privateName,
      'linkedDisplayName': _accountName,
    }),
    'requiresAction': false,
    'surface': _surface,
    'itemKind': 'receipt',
    'eventsPreview': <Object?>[],
  };
}
