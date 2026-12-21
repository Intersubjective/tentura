@TestOn('vm')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/graph/ui/widget/adaptive_context_overlay.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Alex');
const _accountId = 'Ufield0000001';
const _pending = (id: 'PH0123456789ab', name: 'Анна');
const _fieldFetch = 'ConstellationFieldFetch';
const _withdraw = 'PhantomUnmerge';
final _now = DateTime.utc(2026, 12, 20, 12);

void main() {
  test(
    'a full Field fetch requests pending link recipients for owned people',
    () async {
      final wire = _FieldWire();
      await withRemoteWire(
        {},
        wire.sent,
        (remote) async {
          final field = await ConstellationRepository(
            remote,
          ).fetch().timeout(const Duration(seconds: 4));
          expect(field.phantoms.single.id, _pending.id);
          expect(
            wire.fullFetchProposalSelections,
            [true],
            reason:
                'ConstellationFieldFetch must select '
                'constellationField.phantoms.pendingLinkUserId',
          );
        },
        responseFor: wire.respond,
        selectResponse: wire.selectResponse,
      );
    },
  );

  for (final (locale, size, label, surface) in const [
    (Locale('en'), Size(1200, 900), 'Unlink', 'English desktop'),
    (Locale('ru'), kPhoneSurface, 'Разъединить', '375×667 Russian phone'),
  ]) {
    testWidgets('the owner can withdraw an unanswered link on $surface', (
      tester,
    ) async {
      if (size == kPhoneSurface) await usePhoneSurface(tester);
      final wire = _FieldWire();
      await withRemoteWire(
        {},
        wire.sent,
        (remote) async {
          final services = GetIt.I
            ..pushNewScope(
              init: (scope) => scope.registerSingleton<PhantomRepositoryPort>(
                PhantomRepository(remote),
              ),
            );
          addTearDown(services.popScope);
          final fixture = ConstellationStoreFixture(
            ConstellationRepository(remote),
            accountId: _viewer.id,
            now: () => _now,
          );
          final cubit = fixture.createCubit(viewer: _viewer);
          await cubit.load().timeout(const Duration(seconds: 4));
          expect(cubit.state.loadError, isNull);
          expect(wire.sent.first.operationName, _fieldFetch);
          await pumpConstellationBody(
            tester,
            cubit,
            size: size,
            locale: locale,
            disableAnimations: true,
          );
          await _settle(tester);

          final panel = find.byType(AdaptiveContextOverlay);
          Finder inPanel(Finder finder) =>
              find.descendant(of: panel, matching: finder);
          final action = inPanel(find.text(label, findRichText: true));
          Future<void> openEntry() async {
            await _tap(tester, _node('fh:${_pending.id}'));
            expect(inPanel(find.text(_pending.name)), findsWidgets);
            expect(tester.takeException(), isNull);
          }

          await openEntry();
          final panelContext = tester.element(panel);
          expect(MediaQuery.sizeOf(panelContext), size);
          expect(Localizations.localeOf(panelContext), locale);
          expect(wire.writes, isEmpty);
          expect(
            action,
            findsOneWidget,
            reason: 'The owner can unlink before the account answers',
          );
          Phantom entryFromField() => cubit.state.field!.phantoms.singleWhere(
            (person) => person.id == _pending.id,
          );
          expect(entryFromField().pendingLinkUserId, _accountId);
          await tester.ensureVisible(action);
          await _settle(tester);
          final fieldReadsBefore = wire.fieldReads;
          await _tap(tester, action);
          final dialog = find.byType(TenturaConfirmDialog);
          expect(dialog, findsOneWidget, reason: 'Unlink must ask first');
          expect(wire.writes, isEmpty, reason: 'The dialog is still open');
          final copy = L10n.of(tester.element(dialog))!;
          final confirm = find.descendant(
            of: dialog,
            matching: find.text(copy.personLinkUnlink),
          );
          // Pause the two HTTP responses independently. The real client must
          // wait for the mutation result, then apply the refreshed snapshot.
          final mutationReply = wire.mutationReply = Completer<void>();
          final fieldReply = wire.fieldReply = Completer<void>();
          try {
            await _tap(tester, confirm);
            expect(dialog, findsNothing);
            expect(wire.writes, hasLength(1));
            final write = wire.writes.single;
            expect(write.operationName, _withdraw);
            expect(write.variables['phantomId'], _pending.id);
            expect(write.variables['mergeId'], isNull);
            expect(wire.fieldReads, fieldReadsBefore);
            expect(entryFromField().pendingLinkUserId, _accountId);

            mutationReply.complete();
            await _settle(tester);
            expect(wire.fieldReads, greaterThan(fieldReadsBefore));
            expect(entryFromField().pendingLinkUserId, _accountId);

            fieldReply.complete();
            await _settle(tester);
          } finally {
            if (!mutationReply.isCompleted) mutationReply.complete();
            if (!fieldReply.isCompleted) fieldReply.complete();
          }

          // A withdrawal leaves both the private entry and the account on the
          // Field, but the refreshed entry no longer offers Unlink.
          expect(cubit.state.loadError, isNull);
          expect(entryFromField().pendingLinkUserId, isNull);
          expect(_node(_accountId), findsOneWidget);
          if (panel.evaluate().isEmpty) await openEntry();
          expect(inPanel(find.text(_pending.name)), findsWidgets);
          expect(action, findsNothing);
          expect(tester.takeException(), isNull);
        },
        responseFor: wire.respond,
        selectResponse: wire.selectResponse,
      );
    });
  }
}

Finder _node(String id) => find.byKey(TestIds.key(TestIds.graphNode(id)));

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 50),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 4),
  );
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder);
  await _settle(tester);
}

class _FieldWire {
  final sent = <WireSent>[];
  final fullFetchProposalSelections = <bool>[];
  bool _pendingProposal = true;
  Completer<void>? mutationReply;
  Completer<void>? fieldReply;

  // Model the GraphQL transport: the server supplies the proposal field only
  // when the actual HTTP request selects it on an owned person.
  Map<String, dynamic> selectResponse(
    String query,
    Map<String, dynamic> data,
  ) {
    if (data['constellationField'] case final Map<String, dynamic> field) {
      final operation = parseString(
        query,
      ).definitions.whereType<OperationDefinitionNode>().single;
      final root = operation.selectionSet.selections
          .whereType<FieldNode>()
          .singleWhere((node) => node.name.value == 'constellationField');
      final selectsProposal = root.selectionSet!.selections
          .whereType<FieldNode>()
          .where((node) => node.name.value == 'phantoms')
          .expand(
            (node) => node.selectionSet!.selections.whereType<FieldNode>(),
          )
          .any((node) => node.name.value == 'pendingLinkUserId');
      if (operation.name?.value == _fieldFetch) {
        fullFetchProposalSelections.add(selectsProposal);
      }
      if (!selectsProposal) {
        return {
          ...data,
          'constellationField': {
            ...field,
            'phantoms': [
              for (final person
                  in field['phantoms'] as List<Map<String, dynamic>>)
                {...person}..remove('pendingLinkUserId'),
            ],
          },
        };
      }
    }
    return data;
  }

  int get fieldReads =>
      sent.where((call) => call.operationName == _fieldFetch).length;

  Iterable<WireSent> get writes =>
      sent.where((call) => call.operationName.startsWith('Phantom'));

  Future<Map<String, dynamic>> respond(WireSent call) async {
    switch (call.operationName) {
      case _fieldFetch:
        if (fieldReply case final reply?) await reply.future;
        return _snapshot();
      case 'ConstellationAnchorsFetch':
        return _snapshot();
      case _withdraw:
        if (mutationReply case final reply?) await reply.future;
        final withdrawn =
            _pendingProposal &&
            call.variables['phantomId'] == _pending.id &&
            call.variables['mergeId'] == null;
        if (withdrawn) _pendingProposal = false;
        return {'phantomUnmerge': withdrawn};
      default:
        throw StateError('Unexpected operation ${call.operationName}');
    }
  }

  Map<String, dynamic> _snapshot() => constellationFieldWire(
    now: _now,
    viewerId: _viewer.id,
    contacts: const {_accountId: 'Anna Reed'},
    phantoms: [
      {
        ...constellationPhantomWire(
          _pending.id,
          _pending.name,
          now: _now,
        ),
        'pendingLinkUserId': _pendingProposal ? _accountId : null,
      },
    ],
  );
}
