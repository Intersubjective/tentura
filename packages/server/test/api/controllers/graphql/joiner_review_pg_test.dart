@Tags(['pg'])
library;

import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request;
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/people_tags_repository_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/people_tags_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

import '../../../support/account_limit_override_fixture.dart';
import '../../../support/disposable_pg_target.dart';
import '../../../support/invite_unlink_fixture.dart';
import '../../../support/link_proposal_confirm.dart';
import '../../../support/mocks/barrier_lock_step_hook.dart';
import '../../../support/owner_graph_contention.dart';
import '../../../support/phantom_merge_limit_fixture.dart';
import '../../../support/pg_test_public_keys.dart';
import '../../../support/session_database_di_harness.dart';

const _alice = 'U781b40000001';
const _boris = 'U781b40000002';
const _chloe = 'U781b40000003';
const _diana = 'U781b40000004';
const _joiner = 'U781b40000005';
const _other = 'U781b40000006';
const _privateEntryName = 'Private map nickname';
const _privateContactName = 'Private account nickname';
const _privateNote = 'Private reminder for this contact';
const _withdrawalSuccess = {
  'data': {'phantomLinkProposalRemoveMe': true},
};

final _removalTimestamp = isA<String>().having(
  DateTime.tryParse,
  'timestamp',
  isNotNull,
);

const _aliceName = 'Alice Petrov';
const _accountNames = {
  _alice: _aliceName,
  _boris: 'Boris Khan',
  _chloe: 'Chloe Martin',
  _diana: 'Diana Rivera',
  _joiner: 'Uma Bell',
  _other: 'Victor Cole',
};

const _reviewQuery = '''
query MyJoinerReview {
  joinerReview {
    count
    owners { id title }
    pendingProposals { id ownerTitle }
  }
}
''';

const _acknowledgedQuery = '''
query MyJoinerReviewAcknowledgement {
  joinerReview {
    acknowledged
    owners { id }
    pendingProposals { id }
  }
}
''';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_JOINER_REVIEW_TEST_DB',
    defaultNamePrefix: 'tentura_test_joiner_review',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);

  group('Joiner review over V2 GraphQL', () {
    late _Fixture fixture;
    late _Api api;
    final linkBarrier = BarrierLockStepHook();

    setUpAll(() async {
      final previousWarning =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      });
      final session = await setUpDisposablePgWriter(
        target: target,
        createPgmer2Extension: true,
      );
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });
      getIt.registerSingleton<LockStepHook>(linkBarrier);
      await configureSessionDatabaseTestGraph(target.databaseEnv);
      api = _Api((await getIt.getAsync<RootRouter>()).routeHandler());
      fixture = _Fixture(session.writer, api);
    });

    setUp(() => fixture.reset());

    group('Account blocks in joiner review', () {
      for (final (direction, blocker, blocked) in [
        ('When the owner blocks the joiner', _alice, _joiner),
        ('When the joiner blocks the owner', _joiner, _alice),
      ]) {
        group(direction, () {
          test('hides the pending proposal and owner name', () async {
            final proposal = await fixture.proposeLink(_alice);
            _expectReview(await api.review(), proposals: {proposal.id: _alice});

            await fixture.block(blocker: blocker, blocked: blocked);

            final reply = await api.review();
            _expectReview(reply);
            expect(jsonEncode(reply), isNot(contains(_aliceName)));
          });

          test('excludes the inviter from the owner list and count', () async {
            await fixture.acceptInviteFrom(_alice);
            _expectReview(await api.review(), owners: [_alice]);

            await fixture.block(blocker: blocker, blocked: blocked);

            _expectReview(await api.review());
          });

          test(
            'excludes the confirmed link owner from the owner list and count',
            () async {
              final proposal = await fixture.proposeLink(_alice);
              _expectReview(
                await api.review(),
                proposals: {proposal.id: _alice},
              );
              await api.answer(proposal.id, confirm: true);
              _expectReview(await api.review(), owners: [_alice]);

              await fixture.block(blocker: blocker, blocked: blocked);

              _expectReview(await api.review());
            },
          );

          for (final (action, confirm) in [
            ('confirming', true),
            ('rejecting', false),
          ]) {
            test(
              '$action a pending proposal returns the not-found error',
              () async {
                final proposal = await fixture.proposeLink(_alice);
                await fixture.block(blocker: blocker, blocked: blocked);
                final unknown = await api.answerReply(
                  'LPffffffffffff',
                  confirm: confirm,
                );
                expect(unknown['errors'], [
                  containsPair('message', 'Link proposal not found'),
                ], reason: jsonEncode(unknown));

                final reply = await api.answerReply(
                  proposal.id,
                  confirm: confirm,
                );
                final data = reply['data'] as Map<String, Object?>?;

                expect(
                  {
                    'errors': reply['errors'],
                    'answer': data?['phantomLinkProposalAnswer'],
                    'states': await fixture.proposalStates(),
                    'confirmedLinks': await fixture.confirmedLinksFrom(_alice),
                  },
                  {
                    'errors': unknown['errors'],
                    'answer': isNot(true),
                    'states': {proposal.id: 'pending'},
                    'confirmedLinks': isEmpty,
                  },
                );
              },
            );
          }
        });
      }

      test(
        'an inherited block also hides the pending proposal and owner name',
        () async {
          final proposal = await fixture.proposeLink(_alice);
          _expectReview(await api.review(), proposals: {proposal.id: _alice});

          await fixture.block(blocker: _alice, blocked: _boris);
          await fixture.block(
            blocker: _alice,
            blocked: _joiner,
            origin: _boris,
          );

          final reply = await api.review();
          _expectReview(reply);
          expect(jsonEncode(reply), isNot(contains(_aliceName)));
        },
      );

      test('keeps the unblocked owner and proposal visible', () async {
        await fixture.acceptInviteFrom(_alice);
        await fixture.acceptInviteFrom(_chloe);
        final alice = await fixture.proposeLink(_alice);
        final chloe = await fixture.proposeLink(_chloe);
        _expectReview(
          await api.review(),
          owners: [_alice, _chloe],
          proposals: {alice.id: _alice, chloe.id: _chloe},
        );

        await fixture.block(blocker: _alice, blocked: _joiner);

        _expectReview(
          await api.review(),
          owners: [_chloe],
          proposals: {chloe.id: _chloe},
        );
      });

      test(
        'unblocking restores a pending proposal and allows confirmation',
        () async {
          final proposal = await fixture.proposeLink(_alice);
          _expectReview(await api.review(), proposals: {proposal.id: _alice});
          await fixture.block(blocker: _alice, blocked: _joiner);
          final duringBlock = await api.review();
          expect(await fixture.proposalStates(), {proposal.id: 'pending'});

          await fixture.unblock(blocker: _alice, blocked: _joiner);

          _expectReview(await api.review(), proposals: {proposal.id: _alice});
          await api.answer(proposal.id, confirm: true);
          expect(await fixture.proposalStates(), {proposal.id: 'confirmed'});
          _expectReview(await api.review(), owners: [_alice]);
          // Check both sides of the transition even when hiding regresses.
          _expectReview(duringBlock);
        },
      );
    });

    group('Withdrawing from other people’s maps', () {
      test('Remove Me restores the placeholder and rejects pending proposals '
          'without adding to a full tag', () async {
        final linked = await fixture.proposeLink(_alice, withPrivateData: true);
        final pending = await fixture.proposeLink(_boris);
        final tags = getIt<PeopleTagsRepositoryPort>();
        final tag = (await tags.memberships(_alice)).single.tagId;
        final filler = await seedTagFillerMembers(
          fixture._writer,
          owner: _alice,
          tag: tag,
        );
        expect(
          (await tags.memberships(_alice)).single.personIds,
          unorderedEquals([linked.entry, _joiner, ...filler]),
        );
        await api.answer(linked.id, confirm: true);
        final merged = await fixture.privateMapData(_alice, linked.entry);
        expect(merged['merged_user_id'], _joiner);
        expect(merged['note'], isNotNull);
        expect(await fixture.allProposalStates(), {
          linked.id: 'confirmed',
          pending.id: 'pending',
        });
        final unmarked = await fixture.removalMarks();
        expect(unmarked, {linked.entry: null, pending.entry: null});
        expect(
          (await tags.memberships(_alice)).single.personIds,
          unorderedEquals([_joiner, ...filler]),
        );
        await getIt<PeopleTagsCase>().applyMembers(
          ownerId: _alice,
          clientOpId: 'fill-slot-freed-by-link',
          ops: [
            {'tagId': tag, 'personId': _other, 'op': 'add', 'source': 0},
          ],
        );
        final full = [_joiner, _other, ...filler];
        expect(full, hasLength(1000));
        expect(
          (await tags.memberships(_alice)).single.personIds,
          unorderedEquals(full),
        );

        expect(await api.withdrawFromMaps(), _withdrawalSuccess);

        final restored = await fixture.privateMapData(_alice, linked.entry);
        expect(restored['merged_user_id'], isNull);
        expect(restored['note'], merged['note']);
        expect(await fixture.removalMarks(), {
          linked.entry: _removalTimestamp,
          pending.entry: _removalTimestamp,
        });
        expect(
          (await tags.memberships(_alice)).single.personIds,
          unorderedEquals(full),
        );
        expect(await fixture.allProposalStates(), {
          linked.id: 'confirmed',
          pending.id: 'rejected',
        });
      });

      test('Remove Me leaves links and proposals unchanged at the active cap '
          'and succeeds after the owner gets more room', () async {
        final linked = await fixture.proposeLink(_alice);
        final pending = await fixture.proposeLink(_boris);
        await api.answer(linked.id, confirm: true);
        await seedActiveEntriesAtCap(fixture._writer, _alice);

        expect(await fixture.activeEntryCount(_alice), 200);
        final before = await fixture.privateMapData(_alice, linked.entry);
        expect(before['merged_user_id'], _joiner);
        expect(before['current_merge_id'], isA<String>());
        final mergeId = before['current_merge_id']! as String;
        expect(await fixture.mergeUndoTime(_alice, mergeId), isNull);
        final proposals = await fixture.allProposalStates();
        expect(proposals, {linked.id: 'confirmed', pending.id: 'pending'});
        final marks = await fixture.removalMarks();
        expect(marks, hasLength(202));
        expect(marks.values, everyElement(isNull));

        final reply = await api.withdrawFromMaps();

        expect(reply['errors'], [
          containsPair(
            'extensions',
            containsPair('reason', 'phantom_cap_reached'),
          ),
        ], reason: jsonEncode(reply));
        expect(await fixture.activeEntryCount(_alice), 200);
        expect(await fixture.privateMapData(_alice, linked.entry), before);
        expect(await fixture.mergeUndoTime(_alice, mergeId), isNull);
        expect(await fixture.allProposalStates(), proposals);
        expect(await fixture.removalMarks(), marks);

        await insertAccountLimitOverride(
          fixture._writer,
          _alice,
          phantomActiveCap: 300,
        );
        expect(await api.withdrawFromMaps(), _withdrawalSuccess);

        final restored = await fixture.privateMapData(_alice, linked.entry);
        expect(restored['merged_user_id'], isNull);
        expect(restored['current_merge_id'], isNull);
        expect((await fixture.removalMarks())[linked.entry], _removalTimestamp);
        expect(await fixture.activeEntryCount(_alice), 201);
      });

      for (final (lateOwner, ownerDescription) in [
        (_alice, 'the original owner'),
        (_boris, 'a new owner'),
      ]) {
        test(
          'rejects a proposal from $ownerDescription committed while withdrawal waits',
          () async {
            final first = await fixture.proposeLink(_alice);
            final lateEntry = await fixture._createEntry(lateOwner);
            await fixture.allowLink(lateOwner, _joiner);
            await _expectPending(api, _joiner, [first.id]);
            expect(await fixture.removalMarks(), {
              first.entry: null,
              lateEntry: null,
            });

            Future<void> propose() =>
                api.link(lateEntry, owner: lateOwner, recipient: _joiner);
            late Future<Map<String, Object?>> withdrawal;
            Future<void> startWithdrawal() async {
              withdrawal = api.withdrawFromMaps()..ignore();
              expect(await fixture.waitForWithdrawal(withdrawal), isTrue);
            }

            if (lateOwner == _alice) {
              // The actual link request holds the transaction-scoped lock.
              // Its commit makes the new proposal visible and releases the
              // lock that withdrawal is waiting to acquire.
              const checkpoint = LockStepHook.manualLinkAfterInvites;
              linkBarrier.arm(checkpoint);
              final linking = propose()..ignore();
              try {
                await Future.any([
                  linkBarrier.waitUntilReached(checkpoint),
                  linking.then((_) => fail('Link finished before pausing')),
                ]).timeout(ownerGraphWriteLimit);
                await startWithdrawal();
              } finally {
                linkBarrier.release(checkpoint);
                await linking.timeout(ownerGraphWriteLimit);
              }
            } else {
              await whileOwnerGraphScopeHeld(
                getIt<OwnerGraphTransactionPort>(),
                _alice,
                () async {
                  await startWithdrawal();
                  await propose();
                  expect(await fixture.proposalStatesByEntry(), {
                    first.entry: 'pending',
                    lateEntry: 'pending',
                  });
                },
              );
            }
            expect(
              await withdrawal.timeout(ownerGraphWriteLimit),
              _withdrawalSuccess,
            );

            expect(
              {
                'proposal states': await fixture.proposalStatesByEntry(),
                'removal marks': await fixture.removalMarks(),
                'pending queries': await api.pendingProposals(_joiner),
              },
              {
                'proposal states': {
                  first.entry: 'rejected',
                  lateEntry: 'rejected',
                },
                'removal marks': {
                  first.entry: isNotNull,
                  lateEntry: isNotNull,
                },
                'pending queries': {
                  'phantomLinkProposals': isEmpty,
                  'joinerReview': {'pendingProposals': isEmpty},
                },
              },
            );
          },
          tags: ['multi-connection'],
        );
      }

      test(
        'rejects only the caller’s pending proposals, unlinks its confirmed '
        'link and preserves private map data',
        () async {
          final alice = await fixture.proposeLink(
            _alice,
            withPrivateData: true,
          );
          final boris = await fixture.proposeLink(
            _boris,
            withPrivateData: true,
          );
          final confirmed = await fixture.proposeLink(_chloe);
          final rejected = await fixture.proposeLink(_diana);
          final withdrawn = await fixture.proposeLink(_other);
          final forOtherAccount = await fixture.proposeLink(
            _alice,
            recipient: _other,
          );
          final unrelatedEntry = await fixture._createEntry(_alice);
          await api.answer(confirmed.id, confirm: true);
          await api.answer(rejected.id, confirm: false);
          await fixture.undo(owner: _other, entry: withdrawn.entry);

          final before = {
            alice.id: 'pending',
            boris.id: 'pending',
            confirmed.id: 'confirmed',
            rejected.id: 'rejected',
            withdrawn.id: 'withdrawn',
            forOtherAccount.id: 'pending',
          };
          expect(await fixture.allProposalStates(), before);
          await _expectPending(api, _joiner, [alice.id, boris.id]);
          await _expectPending(api, _other, [forOtherAccount.id]);
          final unmarked = {
            alice.entry: null,
            boris.entry: null,
            confirmed.entry: null,
            rejected.entry: null,
            withdrawn.entry: null,
            forOtherAccount.entry: null,
            unrelatedEntry: null,
          };
          expect(await fixture.removalMarks(), unmarked);
          final alicePrivate = await fixture.privateMapData(
            _alice,
            alice.entry,
          );
          final borisPrivate = await fixture.privateMapData(
            _boris,
            boris.entry,
          );
          _expectPrivateMapData(alicePrivate, _alice, alice.entry);
          _expectPrivateMapData(borisPrivate, _boris, boris.entry);

          expect(await api.withdrawFromMaps(), _withdrawalSuccess);

          expect(await fixture.allProposalStates(), {
            ...before,
            alice.id: 'rejected',
            boris.id: 'rejected',
          });
          await _expectPending(api, _joiner, []);
          await _expectPending(api, _other, [forOtherAccount.id]);
          final marked = isA<String>().having(
            DateTime.tryParse,
            'timestamp',
            isNotNull,
          );
          expect(await fixture.removalMarks(), {
            ...unmarked,
            alice.entry: marked,
            boris.entry: marked,
            confirmed.entry: marked,
          });
          expect(
            (await fixture.privateMapData(
              _chloe,
              confirmed.entry,
            ))['merged_user_id'],
            isNull,
            reason: 'The confirmed link is a placeholder again.',
          );
          expect(
            await fixture.privateMapData(_alice, alice.entry),
            alicePrivate,
          );
          expect(
            await fixture.privateMapData(_boris, boris.entry),
            borisPrivate,
          );
        },
      );

      test(
        'confirmed links return to placeholders whose marks only their owners '
        'see',
        () async {
          final alice = await fixture.proposeLink(_alice);
          final boris = await fixture.proposeLink(_boris);
          await api.answer(alice.id, confirm: true);
          await api.answer(boris.id, confirm: true);
          final controls = <String, String>{};
          for (final owner in [_alice, _chloe, _joiner]) {
            final control = await fixture.proposeLink(owner, recipient: _other);
            await api.answer(control.id, confirm: true, actor: _other);
            controls[owner] = control.entry;
          }

          final before = _expectFieldWithBooleanRemovalFlags(
            await api.fieldWithLinkedRemovalMarks(_alice),
            viewer: _alice,
          );
          expect(
            before['peers'],
            contains(
              _linkedPeer(_joiner, alice.entry, removalRequested: false),
            ),
            reason: 'Alice’s Field before the removal request',
          );

          expect(await api.withdrawFromMaps(), _withdrawalSuccess);

          final after = {
            for (final viewer in [_alice, _boris, _chloe, _joiner])
              viewer: _expectFieldWithBooleanRemovalFlags(
                await api.fieldWithLinkedRemovalMarks(viewer),
                viewer: viewer,
              ),
          };
          for (final (owner, entry) in [
            (_alice, alice.entry),
            (_boris, boris.entry),
          ]) {
            final field = after[owner]!;
            expect(
              field['phantoms'],
              contains(
                equals({
                  'id': entry,
                  'ownerId': owner,
                  'removalRequested': true,
                }),
              ),
              reason: 'A marked placeholder in $owner’s Field',
            );
            expect(
              field['peers'],
              isNot(contains(containsPair('mergedPhantomId', entry))),
              reason: 'Nothing in $owner’s Field is still linked to $entry',
            );
          }
          expect(
            after[_alice]!['peers'],
            contains(
              _linkedPeer(_other, controls[_alice]!, removalRequested: false),
            ),
            reason: 'Alice’s link to another account stays',
          );
          for (final viewer in [_chloe, _joiner]) {
            final field = after[viewer]!;
            expect(
              field['peers'],
              contains(
                _linkedPeer(_other, controls[viewer]!, removalRequested: false),
              ),
              reason: 'An unrelated link in $viewer’s Field',
            );
            expect(
              jsonEncode(field),
              allOf(
                isNot(contains('"removalRequested":true')),
                isNot(contains(alice.entry)),
                isNot(contains(boris.entry)),
              ),
              reason: 'Field for $viewer',
            );
          }
        },
      );

      test(
        'only an entry’s owner sees the mark on its placeholder',
        () async {
          final alice = await fixture.proposeLink(_alice);
          final boris = await fixture.proposeLink(_boris);
          final aliceUnmarked = await fixture._createEntry(_alice);
          final joinerEntry = await fixture._createEntry(_joiner);
          final chloeEntry = await fixture._createEntry(_chloe);
          await _expectPending(api, _joiner, [alice.id, boris.id]);
          final reply = await api.withdrawFromMaps();
          expect(reply, _withdrawalSuccess);

          final unmarked = isA<Map<String, Object?>>().having(
            (entry) => entry['removalRequested'],
            'removalRequested',
            isFalse,
          );
          final aliceField = await api.fieldWithRemovalMarks(_alice);
          expect(
            aliceField['phantoms'],
            unorderedEquals([
              {'id': alice.entry, 'ownerId': _alice, 'removalRequested': true},
              allOf(
                containsPair('id', aliceUnmarked),
                containsPair('ownerId', _alice),
                unmarked,
              ),
            ]),
          );
          for (final (actor, entry, mark) in [
            (_boris, boris.entry, true),
            (_joiner, joinerEntry, false),
            (_chloe, chloeEntry, false),
          ]) {
            final override = await api.fieldWithViewerOverride(
              actor: actor,
              viewer: _alice,
            );
            expect(
              override['errors'],
              contains(containsPair('message', contains('viewerId'))),
              reason: 'Alice’s Field requested as $actor',
            );
            expect(override['data'], isNull);

            final field = await api.fieldWithRemovalMarks(actor);
            expect(field['phantoms'], [
              allOf(
                containsPair('id', entry),
                containsPair('ownerId', actor),
                mark ? containsPair('removalRequested', true) : unmarked,
              ),
            ], reason: 'Field requested as $actor');
            expect(
              jsonEncode(field),
              isNot(contains(alice.entry)),
              reason: 'Alice’s private entry in the Field requested as $actor',
            );
          }
        },
      );

      test(
        'succeeds and preserves proposal states and marks when none are pending for the caller',
        () async {
          final answered = await fixture.proposeLink(_alice);
          await api.answer(answered.id, confirm: false);
          final unrelated = await fixture.proposeLink(
            _boris,
            recipient: _other,
          );
          final states = {answered.id: 'rejected', unrelated.id: 'pending'};
          final marks = {answered.entry: null, unrelated.entry: null};
          expect(await fixture.allProposalStates(), states);
          expect(await fixture.removalMarks(), marks);
          await _expectPending(api, _joiner, []);

          expect(await api.withdrawFromMaps(), _withdrawalSuccess);

          expect(await fixture.allProposalStates(), states);
          expect(await fixture.removalMarks(), marks);
        },
      );

      test(
        'a second request preserves the first request’s removal timestamps',
        () async {
          final alice = await fixture.proposeLink(_alice);
          final boris = await fixture.proposeLink(_boris);
          final untouched = await fixture.proposeLink(
            _chloe,
            recipient: _other,
          );
          final before = {
            alice.id: 'pending',
            boris.id: 'pending',
            untouched.id: 'pending',
          };
          expect(await fixture.allProposalStates(), before);
          expect(await fixture.removalMarks(), {
            alice.entry: null,
            boris.entry: null,
            untouched.entry: null,
          });

          expect(await api.withdrawFromMaps(), _withdrawalSuccess);

          final states = await fixture.allProposalStates();
          final marks = await fixture.removalMarks();
          expect(states, {
            ...before,
            alice.id: 'rejected',
            boris.id: 'rejected',
          });
          expect(marks, {
            alice.entry: isNotNull,
            boris.entry: isNotNull,
            untouched.entry: isNull,
          });

          expect(await api.withdrawFromMaps(), _withdrawalSuccess);

          expect(await fixture.allProposalStates(), states);
          expect(await fixture.removalMarks(), marks);
        },
      );
    });

    test(
      'joiner review requires a current link or proposal despite matching names',
      () async {
        await fixture._createEntry(_alice, displayName: 'QA-FX Map');
        await fixture._createEntry(_alice, displayName: 'QA-FX Boris');
        await fixture._createEntry(_chloe, displayName: 'QA-FX Anna');
        final joiner = await fixture.signUpWithInviteFrom(
          _alice,
          entryName: 'QA-FX Anna',
          displayName: 'QA-FX Anna Smith',
        );
        // A visible account matching the name of a private entry has never
        // been linked or proposed by Chloe. Her proposal targets someone else.
        await fixture.allowLink(_chloe, joiner);
        await fixture.allowLink(joiner, _chloe);
        await fixture.proposeLink(_chloe, recipient: _other);
        final pending = await fixture.proposeLink(_boris, recipient: joiner);
        await fixture.acceptInviteFrom(_diana, recipient: joiner);
        final undone = await fixture.acceptInviteFrom(
          _other,
          recipient: joiner,
        );
        await fixture.undo(owner: _other, entry: undone);

        final merges = getIt<PhantomMergeCase>();
        final beforeBlock = await merges.joinerReview(joiner);
        expect(beforeBlock.owners.map((owner) => owner.id), [_alice, _diana]);
        expect(beforeBlock.pendingProposals, [
          (id: pending.id, ownerTitle: _accountNames[_boris]!),
        ]);

        await fixture.block(blocker: _diana, blocked: joiner);
        final afterBlock = await merges.joinerReview(joiner);
        expect(afterBlock.owners, [(id: _alice, title: _aliceName)]);
        expect(afterBlock.pendingProposals, beforeBlock.pendingProposals);
      },
    );

    test(
      'a confirmed link immediately gives only the owner both names in the Field feed',
      () async {
        const name = 'Morgan';
        final entry = await fixture._createEntry(_alice, displayName: name);
        await fixture.allowLink(_alice, _joiner);
        expect(await api.fieldLinkNotices(_alice), isEmpty);

        await api.link(entry, owner: _alice, recipient: _joiner);
        expect(
          await api.fieldLinkNotices(_alice),
          isEmpty,
          reason: 'Nothing is linked until the account answers.',
        );
        await confirmPendingLink(
          (query, variables) => api.post(query, variables, actor: _joiner),
        );
        final receipts = await api.fieldLinkNotices(_alice);

        expect(receipts, [
          allOf(
            containsPair('targetEntityId', entry),
            containsPair('presentationKey', 'person_link_merged'),
            containsPair('sourceEventKey', startsWith('phantomMerged:')),
            containsPair('seenAt', isNull),
          ),
        ]);
        final receipt = receipts.single! as Map<String, Object?>;
        final payload =
            jsonDecode(receipt['presentationPayloadJson']! as String)
                as Map<String, Object?>;
        expect(
          payload,
          allOf(
            containsPair('targetEntityId', entry),
            containsPair('displayName', name),
            containsPair('mergeId', isNotEmpty),
          ),
        );
        expect(
          receipt['sourceEventKey'],
          'phantomMerged:${payload['mergeId']}',
        );
        expect(await api.fieldLinkNotices(_joiner), isEmpty);
        expect(await api.fieldLinkNotices(_other), isEmpty);
        expect(
          payload,
          containsPair('linkedDisplayName', _accountNames[_joiner]),
        );
      },
    );

    test(
      'an invite merge gives the owner the account name but a blocked join does not',
      () async {
        final blockedEntry = await fixture._queueInviteFrom(_boris);
        // The incoming block is after acceptance but before the worker writes
        // either notice. Alice's invite remains eligible for a merge.
        await fixture.block(blocker: _joiner, blocked: _boris);
        final entry = await fixture.acceptInviteFrom(
          _alice,
          entryName: _privateEntryName,
        );
        final blockedField = await api.fieldWithRemovalMarks(_boris);
        expect(
          blockedField['peers'],
          isNot(contains(containsPair('id', _joiner))),
        );
        final blockedNotices = await api.fieldLinkNotices(_boris);
        expect(blockedNotices, [
          allOf(
            containsPair('targetEntityId', blockedEntry),
            containsPair('presentationKey', 'person_link_joined'),
          ),
        ]);
        expect(
          jsonEncode(blockedNotices),
          isNot(contains(_accountNames[_joiner]!)),
        );

        final receipts = await api.fieldLinkNotices(_alice);
        expect(receipts, [
          allOf(
            containsPair('targetEntityId', entry),
            containsPair('presentationKey', 'person_link_merged'),
            containsPair('sourceEventKey', startsWith('phantomMerged:')),
          ),
        ]);
        expect(await api.fieldLinkNotices(_joiner), isEmpty);
        expect(await api.fieldLinkNotices(_other), isEmpty);
        final visibleField = await api.fieldWithRemovalMarks(_alice);
        expect(visibleField['peers'], contains(containsPair('id', _joiner)));

        final receipt = receipts.single! as Map<String, Object?>;
        final payload = jsonDecode(
          receipt['presentationPayloadJson']! as String,
        );
        expect(
          payload,
          allOf(
            containsPair('displayName', _privateEntryName),
            containsPair('linkedDisplayName', _accountNames[_joiner]),
          ),
        );
      },
    );

    test(
      'shows account names for both signup and later invitation merges',
      () async {
        final recipient = await fixture.signUpWithInviteFrom(_alice);
        await fixture.acceptInviteFrom(_boris, recipient: recipient);

        _expectReview(
          await api.review(actor: recipient),
          owners: [_alice, _boris],
        );
      },
    );

    test('counts an owner once after two separate invitation merges', () async {
      final first = await fixture.acceptInviteFrom(_alice);
      final second = await fixture.acceptInviteFrom(_alice);
      expect(first, isNot(second));

      _expectReview(await api.review(), owners: [_alice]);
    });

    test('drops just the owner whose invitation merge was undone', () async {
      final entry = await fixture.acceptInviteFrom(_alice);
      await fixture.acceptInviteFrom(_boris);

      final before = await api.review();
      await fixture.undo(owner: _alice, entry: entry);
      final after = await api.review();

      _expectReview(before, owners: [_alice, _boris]);
      _expectReview(after, owners: [_boris]);
    });

    test(
      'shows the proposing account name and an answerable proposal ID',
      () async {
        final proposal = await fixture.proposeLink(_alice);
        final review = await api.review();
        _expectReview(review, proposals: {proposal.id: _alice});

        final payload = review['data']! as Map<String, Object?>;
        final result = payload['joinerReview']! as Map<String, Object?>;
        final entries = result['pendingProposals']! as List<Object?>;
        final entry = entries.single! as Map<String, Object?>;
        await api.answer(entry['id']! as String, confirm: true);
        expect(await fixture.proposalStates(), {proposal.id: 'confirmed'});
      },
    );

    test('lists only proposals awaiting an answer', () async {
      final confirmed = await fixture.proposeLink(_alice);
      final rejected = await fixture.proposeLink(_boris);
      final withdrawn = await fixture.proposeLink(_chloe);
      final pending = await fixture.proposeLink(_diana);
      await api.answer(confirmed.id, confirm: true);
      await api.answer(rejected.id, confirm: false);
      await fixture.undo(owner: _chloe, entry: withdrawn.entry);

      expect(await fixture.proposalStates(), {
        confirmed.id: 'confirmed',
        rejected.id: 'rejected',
        withdrawn.id: 'withdrawn',
        pending.id: 'pending',
      });
      _expectReview(
        await api.review(),
        owners: [_alice],
        proposals: {pending.id: _diana},
      );
    });

    test('counts a manual link only after the recipient confirms it', () async {
      await fixture.acceptInviteFrom(_boris);
      final proposal = await fixture.proposeLink(_alice);

      final before = await api.review();
      await api.answer(proposal.id, confirm: true);
      final after = await api.review();

      _expectReview(before, owners: [_boris], proposals: {proposal.id: _alice});
      _expectReview(after, owners: [_alice, _boris]);
    });

    test(
      'reading twice leaves all proposals pending and the owners unchanged',
      () async {
        await fixture.acceptInviteFrom(_boris);
        final first = await fixture.proposeLink(_alice);
        final second = await fixture.proposeLink(_chloe);
        final pending = {first.id: 'pending', second.id: 'pending'};
        expect(await fixture.proposalStates(), pending);

        final firstRead = await api.review();
        expect(await fixture.proposalStates(), pending);
        final secondRead = await api.review();
        expect(await fixture.proposalStates(), pending);

        final proposals = {first.id: _alice, second.id: _chloe};
        _expectReview(firstRead, owners: [_boris], proposals: proposals);
        _expectReview(secondRead, owners: [_boris], proposals: proposals);
      },
    );

    test('another signed-in account receives only its own review', () async {
      await fixture.acceptInviteFrom(_alice);
      await fixture.acceptInviteFrom(_boris);
      final proposal = await fixture.proposeLink(_alice);
      await fixture.acceptInviteFrom(_chloe, recipient: _other);

      final joiner = await api.review();
      final other = await api.review(actor: _other);

      _expectReview(other, owners: [_chloe]);
      _expectReview(
        joiner,
        owners: [_alice, _boris],
        proposals: {proposal.id: _alice},
      );
    });

    test('requires sign-in before returning review data', () async {
      await fixture.acceptInviteFrom(_alice);
      await fixture.proposeLink(_boris);

      final reply = await api.review(actor: null);

      expect(reply['errors'], [
        containsPair('extensions', containsPair('code', '1102')),
      ], reason: jsonEncode(reply));
      expect((reply['data'] as Map<String, Object?>?)?['joinerReview'], isNull);
    });

    test('returns zero and empty lists for an account with no links', () async {
      _expectReview(await api.review());
    });

    group('Joiner review acknowledgement', () {
      test(
        'is false until the account acknowledges what it was shown, then '
        'true with the review unchanged',
        () async {
          await fixture.acceptInviteFrom(_boris);
          final p1 = await fixture.proposeLink(_alice);
          _expectAcknowledged(
            await api.acknowledgement(),
            false,
            owners: [_boris],
            proposals: [p1.id],
          );

          await api.acknowledge(proposals: [p1.id], owners: [_boris]);

          _expectAcknowledged(
            await api.acknowledgement(),
            true,
            owners: [_boris],
            proposals: [p1.id],
          );
          _expectReview(
            await api.review(),
            owners: [_boris],
            proposals: {p1.id: _alice},
          );
          expect(await fixture.proposalStates(), {p1.id: 'pending'});
        },
      );

      test('survives a new sign-in of the same account', () async {
        await fixture.acceptInviteFrom(_boris);
        final p1 = await fixture.proposeLink(_alice);
        await api.acknowledge(proposals: [p1.id], owners: [_boris]);

        final token = fixture.newSignIn(_joiner);
        _expectAcknowledged(
          await api.acknowledgementWithToken(token),
          true,
          owners: [_boris],
          proposals: [p1.id],
        );
      });

      test(
        'a new proposal reopens the review until it is acknowledged too',
        () async {
          await fixture.acceptInviteFrom(_boris);
          final p1 = await fixture.proposeLink(_alice);
          await api.acknowledge(proposals: [p1.id], owners: [_boris]);

          final p2 = await fixture.proposeLink(_chloe);
          _expectAcknowledged(
            await api.acknowledgement(),
            false,
            owners: [_boris],
            proposals: [p1.id, p2.id],
          );

          await api.acknowledge(proposals: [p1.id, p2.id], owners: [_boris]);
          _expectAcknowledged(
            await api.acknowledgement(),
            true,
            owners: [_boris],
            proposals: [p1.id, p2.id],
          );
        },
      );

      test('a new owner reopens the review with no new proposal', () async {
        await fixture.acceptInviteFrom(_boris);
        final p1 = await fixture.proposeLink(_alice);
        await api.acknowledge(proposals: [p1.id], owners: [_boris]);

        await fixture.acceptInviteFrom(_chloe);

        _expectAcknowledged(
          await api.acknowledgement(),
          false,
          owners: [_boris, _chloe],
          proposals: [p1.id],
        );
      });

      test('covers only the proposals the account submitted', () async {
        await fixture.acceptInviteFrom(_boris);
        final p1 = await fixture.proposeLink(_alice);
        final p2 = await fixture.proposeLink(_chloe);

        await api.acknowledge(proposals: [p1.id], owners: [_boris]);

        _expectAcknowledged(
          await api.acknowledgement(),
          false,
          owners: [_boris],
          proposals: [p1.id, p2.id],
        );
      });

      test('covers only the owners the account submitted', () async {
        await fixture.acceptInviteFrom(_boris);
        await fixture.acceptInviteFrom(_chloe);
        final p1 = await fixture.proposeLink(_alice);

        await api.acknowledge(proposals: [p1.id], owners: [_boris]);

        _expectAcknowledged(
          await api.acknowledgement(),
          false,
          owners: [_boris, _chloe],
          proposals: [p1.id],
        );
      });

      test(
        'stays acknowledged when proposals are answered or withdrawn and a '
        'merge is undone',
        () async {
          final borisEntry = await fixture.acceptInviteFrom(_boris);
          await fixture.acceptInviteFrom(_diana);
          final rejected = await fixture.proposeLink(_alice);
          final withdrawn = await fixture.proposeLink(_chloe);
          await api.acknowledge(
            proposals: [rejected.id, withdrawn.id],
            owners: [_boris, _diana],
          );

          await api.answer(rejected.id, confirm: false);
          _expectAcknowledged(
            await api.acknowledgement(),
            true,
            owners: [_boris, _diana],
            proposals: [withdrawn.id],
          );

          await fixture.undo(owner: _chloe, entry: withdrawn.entry);
          _expectAcknowledged(
            await api.acknowledgement(),
            true,
            owners: [_boris, _diana],
            proposals: [],
          );

          await fixture.undo(owner: _boris, entry: borisEntry);
          _expectAcknowledged(
            await api.acknowledgement(),
            true,
            owners: [_diana],
            proposals: [],
          );
        },
      );

      test('is stored for each account separately', () async {
        await fixture.acceptInviteFrom(_boris);
        final mine = await fixture.proposeLink(_alice);
        final theirs = await fixture.proposeLink(_chloe, recipient: _other);

        await api.acknowledge(proposals: [mine.id], owners: [_boris]);

        _expectAcknowledged(
          await api.acknowledgement(),
          true,
          owners: [_boris],
          proposals: [mine.id],
        );
        _expectAcknowledged(
          await api.acknowledgement(actor: _other),
          false,
          owners: [],
          proposals: [theirs.id],
        );
      });
    });

    test(
      'the schema limits the caller’s review to public owner and proposal fields',
      () async {
        final queryType = await api.schemaType('Query');
        final review = _schemaFields(queryType)['joinerReview'];
        expect(review, isNotNull, reason: 'V2 Query must expose joinerReview');
        expect(
          review!['args'],
          isEmpty,
          reason: 'The JWT selects the recipient',
        );

        final reviewFields = _schemaFields(
          await api.schemaType(
            _namedType(review['type']! as Map<String, Object?>),
          ),
        );
        expect(
          reviewFields.keys,
          unorderedEquals([
            'count',
            'owners',
            'pendingProposals',
            'acknowledged',
          ]),
        );

        final ownerType = reviewFields['owners']!['type']!;
        final ownerFields = _schemaFields(
          await api.schemaType(
            _namedType(ownerType as Map<String, Object?>),
          ),
        );
        expect(ownerFields.keys, unorderedEquals(['id', 'title']));

        final proposalType = reviewFields['pendingProposals']!['type']!;
        final proposalFields = _schemaFields(
          await api.schemaType(
            _namedType(proposalType as Map<String, Object?>),
          ),
        );
        expect(proposalFields.keys, unorderedEquals(['id', 'ownerTitle']));
      },
    );
  }, skip: skip);
}

Future<void> _expectPending(_Api api, String actor, List<String> ids) async {
  final data = await api.pendingProposals(actor);
  final expected = unorderedEquals([
    for (final id in ids) {'id': id},
  ]);
  expect(data, {
    'phantomLinkProposals': expected,
    'joinerReview': {'pendingProposals': expected},
  });
}

/// The owner's private data on an entry whose link is still pending.
void _expectPrivateMapData(
  Map<String, Object?> record,
  String owner,
  String entry,
) {
  final tag = 'PT${entry.substring(2)}';
  final privateRows = {
    'pin': {
      'viewer_id': owner,
      'phantom_id': entry,
      'x_units': 1.25,
      'y_units': 2.5,
    },
    'entry_tag': {'tag_id': tag, 'owner_id': owner, 'phantom_id': entry},
    'account_tag': {'tag_id': tag, 'owner_id': owner, 'person_id': _joiner},
    'note': {
      'owner_id': owner,
      'subject_phantom_id': entry,
      'body': _privateNote,
    },
    'contact': {
      'viewer_id': owner,
      'subject_id': _joiner,
      'contact_name': _privateContactName,
    },
  };
  for (final row in privateRows.entries) {
    final raw = record[row.key];
    expect(raw, isA<String>(), reason: 'Missing ${row.key} for $owner');
    final decoded = jsonDecode(raw! as String);
    for (final field in row.value.entries) {
      expect(
        decoded,
        containsPair(field.key, field.value),
        reason: '${row.key} for $owner',
      );
    }
  }
  expect(record, containsPair('display_name', _privateEntryName));
  expect(record, containsPair('merged_user_id', isNull));
  expect(record, containsPair('current_merge_id', isNull));
}

void _expectAcknowledged(
  Map<String, Object?> reply,
  bool acknowledged, {
  required List<String> owners,
  required List<String> proposals,
}) {
  expect(reply['errors'], isNull, reason: jsonEncode(reply));
  expect(reply['data'], {
    'joinerReview': {
      'acknowledged': acknowledged,
      'owners': unorderedEquals([
        for (final owner in owners) {'id': owner},
      ]),
      'pendingProposals': unorderedEquals([
        for (final proposal in proposals) {'id': proposal},
      ]),
    },
  });
}

void _expectReview(
  Map<String, Object?> reply, {
  List<String> owners = const [],
  Map<String, String> proposals = const {},
}) {
  expect(reply['errors'], isNull, reason: jsonEncode(reply));
  expect(reply['data'], {
    'joinerReview': {
      'count': owners.length,
      'owners': unorderedEquals([
        for (final owner in owners)
          {'id': owner, 'title': _accountNames[owner]},
      ]),
      'pendingProposals': unorderedEquals([
        for (final proposal in proposals.entries)
          {'id': proposal.key, 'ownerTitle': _accountNames[proposal.value]},
      ]),
    },
  });
}

Map<String, Map<String, Object?>> _schemaFields(Map<String, Object?> type) => {
  for (final field
      in (type['fields']! as List<Object?>).cast<Map<String, Object?>>())
    field['name']! as String: field,
};

String _namedType(Map<String, Object?> type) =>
    type['name'] as String? ??
    _namedType(type['ofType']! as Map<String, Object?>);

Map<String, Object?> _expectFieldWithBooleanRemovalFlags(
  Map<String, Object?> reply, {
  required String viewer,
}) {
  expect(
    reply['errors'],
    isNull,
    reason: 'Field for $viewer: ${jsonEncode(reply)}',
  );
  final data = reply['data']! as Map<String, Object?>;
  final field = data['constellationField']! as Map<String, Object?>;
  expect(
    field['phantoms'],
    isA<List<Object?>>().having(
      (rows) => rows,
      'phantom rows',
      everyElement(containsPair('removalRequested', isA<bool>())),
    ),
    reason: 'Every phantom in $viewer’s Field must have a JSON Boolean flag',
  );
  return field;
}

Matcher _linkedPeer(
  String user,
  String entry, {
  required bool removalRequested,
}) => equals({
  'id': user,
  'mergedPhantomId': entry,
  'removalRequested': removalRequested,
});

final class _Api {
  const _Api(this._handler);

  final Handler _handler;

  Future<Map<String, Object?>> review({String? actor = _joiner}) =>
      _graphql(_reviewQuery, const {}, actor: actor);

  Future<Map<String, Object?>> acknowledgement({String actor = _joiner}) =>
      _graphql(_acknowledgedQuery, const {}, actor: actor);

  Future<Map<String, Object?>> acknowledgementWithToken(String token) =>
      _graphql(_acknowledgedQuery, const {}, actor: null, token: token);

  Future<void> acknowledge({
    required List<String> proposals,
    required List<String> owners,
    String actor = _joiner,
  }) => mutate(
    'joinerReviewAcknowledge',
    r'mutation Acknowledge($proposalIds: [String!]!, $ownerIds: [String!]!) {'
        r' joinerReviewAcknowledge(proposalIds: $proposalIds,'
        r' ownerIds: $ownerIds) }',
    {'proposalIds': proposals, 'ownerIds': owners},
    actor: actor,
  );

  Future<List<Object?>> fieldLinkNotices(String actor) async {
    final reply = await _graphql(
      '''
query FieldLinkNotices {
  attentionFeed(view: "all", surface: "fieldPersonLinks") {
    page {
      items { targetEntityId presentationKey sourceEventKey seenAt presentationPayloadJson }
    }
  }
}
''',
      const {},
      actor: actor,
    );
    expect(reply['errors'], isNull, reason: jsonEncode(reply));
    final data = reply['data']! as Map<String, Object?>;
    final feed = data['attentionFeed']! as Map<String, Object?>;
    final page = feed['page']! as Map<String, Object?>;
    return page['items']! as List<Object?>;
  }

  Future<Map<String, Object?>> withdrawFromMaps() => _graphql(
    'mutation WithdrawFromMaps { phantomLinkProposalRemoveMe }',
    const {},
    actor: _joiner,
  );

  Future<void> link(
    String entry, {
    required String owner,
    required String recipient,
  }) => mutate(
    'phantomLink',
    r'mutation Link($phantomId: String!, $userId: String!) {'
        r' phantomLink(phantomId: $phantomId, userId: $userId) }',
    {'phantomId': entry, 'userId': recipient},
    actor: owner,
  );

  Future<Map<String, Object?>> pendingProposals(String actor) async {
    final reply = await _graphql(
      '''
query PendingMapLinks {
  phantomLinkProposals { id }
  joinerReview { pendingProposals { id } }
}
''',
      const {},
      actor: actor,
    );
    expect(reply['errors'], isNull, reason: jsonEncode(reply));
    return reply['data']! as Map<String, Object?>;
  }

  Future<Map<String, Object?>> fieldWithViewerOverride({
    required String actor,
    required String viewer,
  }) => _graphql(
    r'query ReadAnotherField($viewerId: String!) {'
    r' constellationField(viewerId: $viewerId) { phantoms { id } } }',
    {'viewerId': viewer},
    actor: actor,
  );

  Future<Map<String, Object?>> fieldWithRemovalMarks(String actor) async {
    final reply = await _graphql(
      '''
query PrivateMapEntries {
  constellationField {
    phantoms { id ownerId removalRequested }
    peers { id mergedPhantomId }
    linkHints { phantomId userId }
  }
}
''',
      const {},
      actor: actor,
    );
    return _expectFieldWithBooleanRemovalFlags(reply, viewer: actor);
  }

  Future<Map<String, Object?>> fieldWithLinkedRemovalMarks(String actor) =>
      _graphql(
        '''
query LinkedPeopleAndPrivateEntries {
  constellationField {
    phantoms { id ownerId removalRequested }
    peers { id mergedPhantomId removalRequested }
    linkHints { phantomId userId }
  }
}
''',
        const {},
        actor: actor,
      );

  Future<void> answer(
    String id, {
    required bool confirm,
    String actor = _joiner,
  }) async {
    final reply = await answerReply(id, confirm: confirm, actor: actor);
    expect(reply['errors'], isNull, reason: jsonEncode(reply));
    expect(reply['data'], {'phantomLinkProposalAnswer': true});
  }

  Future<Map<String, Object?>> answerReply(
    String id, {
    required bool confirm,
    String actor = _joiner,
  }) => _graphql(
    r'mutation Answer($id: String!, $confirm: Boolean!) {'
    r' phantomLinkProposalAnswer(id: $id, confirm: $confirm) }',
    {'id': id, 'confirm': confirm},
    actor: actor,
  );

  Future<void> mutate(
    String field,
    String query,
    Map<String, Object?> variables, {
    required String actor,
  }) async {
    final reply = await _graphql(query, variables, actor: actor);
    expect(reply['errors'], isNull, reason: jsonEncode(reply));
    expect(reply['data'], {field: true});
  }

  Future<Map<String, Object?>> schemaType(String name) async {
    final reply = await _graphql(
      r'''
query ReviewSchemaType($name: String!) {
  __type(name: $name) {
    fields(includeDeprecated: true) {
      name
      args { name }
      type { name ofType { name ofType { name ofType { name } } } }
    }
  }
}
''',
      {'name': name},
      actor: _joiner,
    );
    expect(reply['errors'], isNull, reason: jsonEncode(reply));
    final data = reply['data']! as Map<String, Object?>;
    expect(data['__type'], isA<Map<String, Object?>>(), reason: name);
    return data['__type']! as Map<String, Object?>;
  }

  Future<Map<String, Object?>> post(
    String query,
    Map<String, Object?> variables, {
    required String actor,
  }) => _graphql(query, variables, actor: actor);

  Future<Map<String, Object?>> _graphql(
    String query,
    Map<String, Object?> variables, {
    required String? actor,
    String? token,
  }) async {
    final bearer =
        token ??
        switch (actor) {
          final String actor =>
            getIt<AuthCase>().issueAccessToken(actor).rawToken,
          null => null,
        };
    final response = await _handler(
      Request(
        'POST',
        Uri.parse('http://127.0.0.1:2080/api/v2/graphql'),
        headers: {
          'content-type': 'application/json',
          if (bearer != null) 'authorization': 'Bearer $bearer',
        },
        body: jsonEncode({'query': query, 'variables': variables}),
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return jsonDecode(body) as Map<String, Object?>;
  }
}

final class _Fixture {
  _Fixture(this._writer, this._api);

  final Connection _writer;
  final _Api _api;
  int _entryNumber = 0;

  Future<void> block({
    required String blocker,
    required String blocked,
    String? origin,
  }) async {
    await _writer.execute(
      Sql.named('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@blocker, @blocked, @origin)
'''),
      parameters: {
        'blocker': blocker,
        'blocked': blocked,
        'origin': origin ?? blocked,
      },
    );
  }

  /// A new sign-in of [account]: a freshly issued access token, through the
  /// same token path every other request in this file uses.
  String newSignIn(String account) =>
      getIt<AuthCase>().issueAccessToken(account).rawToken;

  Future<void> unblock({
    required String blocker,
    required String blocked,
  }) async {
    await _writer.execute(
      Sql.named('''
DELETE FROM public.user_block
WHERE blocker_id = @blocker AND blocked_id = @blocked AND origin_id = @blocked
'''),
      parameters: {'blocker': blocker, 'blocked': blocked},
    );
  }

  Future<Result> confirmedLinksFrom(String owner) => _ownerSql(
    owner,
    '''
SELECT m.id FROM public.phantom_merge m
JOIN public.phantom_link_proposal p ON p.merge_id = m.id
WHERE m.owner_id = @owner AND m.user_id = @joiner
  AND p.state = 'confirmed' AND m.undone_at IS NULL
''',
    {'joiner': _joiner},
  );

  Future<void> reset() async {
    await _writer.execute('TRUNCATE TABLE public."user" CASCADE');
    for (final (index, account) in _accountNames.entries.indexed) {
      await _writer.execute(
        Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @name, @key)
'''),
        parameters: {
          'id': account.key,
          'name': account.value,
          'key': pgTestPublicKey('joiner-review', index + 1),
        },
      );
    }
    _entryNumber = 0;
  }

  Future<String> acceptInviteFrom(
    String owner, {
    String recipient = _joiner,
    String? entryName,
  }) async {
    final entry = await _queueInviteFrom(
      owner,
      recipient: recipient,
      entryName: entryName,
    );
    await _finishInviteMerge(owner, entry, recipient: recipient, origin: 2);
    return entry;
  }

  Future<String> _queueInviteFrom(
    String owner, {
    String recipient = _joiner,
    String? entryName,
  }) async {
    final invite = await _createInvite(owner, entryName: entryName);
    await _api.mutate(
      'invitationAccept',
      r'mutation Accept($id: String!) { invitationAccept(id: $id) }',
      {'id': invite.code},
      actor: recipient,
    );
    return invite.entry;
  }

  Future<String> signUpWithInviteFrom(
    String owner, {
    String? entryName,
    String displayName = 'New account',
  }) async {
    final invite = await _createInvite(owner, entryName: entryName);
    final signup = await getIt<CredentialAuthCase>().resolveOrCreate(
      type: CredentialType.emailOtp,
      identifier: 'joiner-review@example.test',
      displayName: displayName,
      inviteId: invite.code,
    );
    expect(signup.isNewAccount, isTrue);
    await _finishInviteMerge(
      owner,
      invite.entry,
      recipient: signup.accountId,
      origin: 1,
    );
    return signup.accountId;
  }

  Future<({String code, String entry})> _createInvite(
    String owner, {
    String? entryName,
  }) async {
    final entry = await _createEntry(owner, displayName: entryName);
    final invite = await _ownerSql(
      owner,
      '''
INSERT INTO public.invitation (user_id, phantom_id, addressee_name)
VALUES (@owner, @entry, 'Private invitation addressee') RETURNING id
''',
      {'entry': entry},
    );
    return (code: invite.single.single! as String, entry: entry);
  }

  Future<void> _finishInviteMerge(
    String owner,
    String entry, {
    required String recipient,
    required int origin,
  }) async {
    await getIt<PhantomMergeCase>().runDue(
      leaseOwner: 'joiner-review-test-worker',
      clock: DateTime.timestamp,
    );
    final current = await _ownerSql(
      owner,
      '''
SELECT merged_user_id, merge_origin, current_merge_id FROM public.phantom
WHERE id = @entry AND owner_id = @owner
''',
      {'entry': entry},
    );
    expect(current, [
      [recipient, origin, isA<String>()],
    ], reason: 'Invitation merge for $entry');
  }

  Future<({String id, String entry})> proposeLink(
    String owner, {
    String recipient = _joiner,
    bool withPrivateData = false,
  }) async {
    final entry = await _createEntry(
      owner,
      displayName: withPrivateData ? _privateEntryName : null,
    );
    if (withPrivateData) {
      await _seedPrivateMapData(owner, entry, recipient);
    }
    await allowLink(owner, recipient);
    await _api.link(entry, owner: owner, recipient: recipient);
    final proposals = await _ownerSql(
      owner,
      '''
SELECT p.id, p.state, p.merge_id FROM public.phantom_link_proposal p
WHERE p.phantom_id = @entry AND p.owner_id = @owner AND p.user_id = @user
''',
      {'entry': entry, 'user': recipient},
    );
    expect(proposals, [
      [matches(r'^LP[0-9a-f]{12}$'), 'pending', isNull],
    ], reason: 'A link merges nothing until the account answers.');
    return (id: proposals.single[0]! as String, entry: entry);
  }

  Future<void> allowLink(String owner, String recipient) async {
    await _writer.execute(
      Sql.named('''
INSERT INTO public.vote_user (subject, object, amount) VALUES (@owner, @user, 1)
ON CONFLICT DO NOTHING
'''),
      parameters: {'owner': owner, 'user': recipient},
    );
  }

  Future<bool> waitForWithdrawal(Future<Map<String, Object?>> withdrawal) =>
      waitsForOwnerGraphScope(_writer, _alice, withdrawal);

  Future<Map<String, String>> proposalStatesByEntry() async {
    final result = await _writer.execute('''
SELECT p.phantom_id, p.state
FROM public.phantom_link_proposal p
''');
    return {for (final row in result) row[0]! as String: row[1]! as String};
  }

  Future<void> undo({required String owner, required String entry}) async {
    final current = await _ownerSql(
      owner,
      '''
SELECT current_merge_id FROM public.phantom WHERE id = @entry AND owner_id = @owner
''',
      {'entry': entry},
    );
    // Without a merge, unlinking withdraws the pending proposal.
    final mergeId = current.single.single;
    if (mergeId != null) await seedOtherConnection(_writer, owner);
    await _api.mutate(
      'phantomUnmerge',
      r'mutation Undo($phantomId: String!, $mergeId: String) {'
          r' phantomUnmerge(phantomId: $phantomId, mergeId: $mergeId,'
          r' confirmTrustLoss: true) }',
      {'phantomId': entry, 'mergeId': mergeId},
      actor: owner,
    );
  }

  Future<Map<String, String>> proposalStates() async {
    final result = await _writer.execute(
      Sql.named(
        'SELECT id, state FROM public.phantom_link_proposal WHERE user_id = @user',
      ),
      parameters: {'user': _joiner},
    );
    return {for (final row in result) row[0]! as String: row[1]! as String};
  }

  Future<Map<String, String>> allProposalStates() async {
    final result = await _writer.execute(
      'SELECT id, state FROM public.phantom_link_proposal',
    );
    return {for (final row in result) row[0]! as String: row[1]! as String};
  }

  Future<Object?> activeEntryCount(String owner) async => (await _ownerSql(
    owner,
    'SELECT count(*) FROM public.phantom WHERE owner_id = @owner AND merged_at IS NULL',
    const {},
  )).single.single;

  Future<Object?> mergeUndoTime(
    String owner,
    String mergeId,
  ) async => (await _ownerSql(
    owner,
    'SELECT undone_at FROM public.phantom_merge WHERE owner_id = @owner AND id = @merge',
    {'merge': mergeId},
  )).single.single;

  Future<Map<String, String?>> removalMarks() async {
    // Reading the optional JSON key lets the baseline reach the mutation even
    // before the column exists. The affected entries must later have timestamps.
    final result = await _writer.execute(
      "SELECT id, to_jsonb(p)->>'removal_requested_at' FROM public.phantom p",
    );
    return {for (final row in result) row[0]! as String: row[1] as String?};
  }

  Future<void> _seedPrivateMapData(
    String owner,
    String entry,
    String recipient,
  ) async {
    final suffix = entry.substring(2);
    final tag = 'PT$suffix';
    await _ownerSql(
      owner,
      '''
INSERT INTO public.person_tag (id, owner_id, name, glyph, color, ord)
VALUES (@tag, @owner, 'Neighbours', 'N', 0, 0)
''',
      {'tag': tag},
    );
    await _ownerSql(
      owner,
      '''
INSERT INTO public.phantom_tag_member (tag_id, owner_id, phantom_id, source)
VALUES (@tag, @owner, @entry, 0)
''',
      {'tag': tag, 'entry': entry},
    );
    await _ownerSql(
      owner,
      '''
INSERT INTO public.person_tag_member (tag_id, owner_id, person_id, source)
VALUES (@tag, @owner, @recipient, 0)
''',
      {'tag': tag, 'recipient': recipient},
    );
    await _ownerSql(
      owner,
      '''
INSERT INTO public.user_contact (viewer_id, subject_id, contact_name)
VALUES (@owner, @recipient, @name)
''',
      {'recipient': recipient, 'name': _privateContactName},
    );
    await _ownerSql(
      owner,
      '''
INSERT INTO public.constellation_anchor_cursor (viewer_id) VALUES (@owner)
''',
      const {},
    );
    await _ownerSql(
      owner,
      '''
INSERT INTO public.constellation_anchor (
  id, viewer_id, phantom_id, x_units, y_units,
  coordinate_space_version, revision, placed_at
) VALUES (@id, @owner, @entry, 1.25, 2.5, 1, 0, 'epoch')
''',
      {'id': 'CA$suffix', 'entry': entry},
    );
    await _ownerSql(
      owner,
      '''
INSERT INTO public.person_note (owner_id, subject_phantom_id, body)
VALUES (@owner, @entry, @body)
''',
      {'entry': entry, 'body': _privateNote},
    );
  }

  Future<Map<String, Object?>> privateMapData(
    String owner,
    String entry,
  ) async {
    final rows = await _ownerSql(
      owner,
      '''
SELECT
  (SELECT to_jsonb(a)::text FROM public.constellation_anchor a
   WHERE a.viewer_id = @owner AND (a.phantom_id = @entry
     OR (a.target_kind = 'PERSON' AND a.target_id = @user))) AS pin,
  (SELECT to_jsonb(m)::text FROM public.phantom_tag_member m
   WHERE m.owner_id = @owner AND m.phantom_id = @entry) AS entry_tag,
  (SELECT to_jsonb(m)::text FROM public.person_tag_member m
   WHERE m.owner_id = @owner AND m.person_id = @user) AS account_tag,
  (SELECT to_jsonb(n)::text FROM public.person_note n
   WHERE n.owner_id = @owner AND n.subject_phantom_id = @entry) AS note,
  (SELECT to_jsonb(c)::text FROM public.user_contact c
   WHERE c.viewer_id = @owner AND c.subject_id = @user) AS contact,
  p.display_name, p.merged_user_id, p.current_merge_id
FROM public.phantom p WHERE p.owner_id = @owner AND p.id = @entry
''',
      {'entry': entry, 'user': _joiner},
    );
    return rows.single.toColumnMap();
  }

  Future<String> _createEntry(String owner, {String? displayName}) async {
    final number = ++_entryNumber;
    final entry = 'PH${number.toRadixString(16).padLeft(12, '0')}';
    await _ownerSql(
      owner,
      '''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES (@entry, @owner, @name)
''',
      {'entry': entry, 'name': displayName ?? 'Private map nickname $number'},
    );
    return entry;
  }

  Future<Result> _ownerSql(
    String owner,
    String sql,
    Map<String, Object?> parameters,
  ) => _writer.executeWithOwnerScopes(
    [owner],
    Sql.named(sql),
    parameters: {'owner': owner, ...parameters},
  );
}
