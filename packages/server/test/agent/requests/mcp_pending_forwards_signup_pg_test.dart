@Tags(['pg', 'multi-connection'])
library;

import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

import 'mcp_forward_controls_fixture.dart';

Future<void> main() => registerGrantTests(
  'personal_delivery',
  (fixture) {
    for (final order in ['revoke first', 'signup first', 'concurrent']) {
      test(
        'personal invitation: $order leaves one winner and matching pending history',
        () async {
          final api = fixture();
          final share = await ForwardShare.create(api);
          final saved = await SavedForward.save(share);
          final actor = await controlGrant(
            api,
            scopes: [readScope, 'people.write'],
          );
          Future<http.Response> revoke() => actor.call(
            'tentura_invitation_delete',
            'remove-link',
            {'id': saved.code},
          );
          Future<String?> signup() async {
            try {
              final joined = await getIt<CredentialAuthCase>().resolveOrCreate(
                type: CredentialType.emailOtp,
                identifier: 'invitee-${saved.id.toLowerCase()}@example.test',
                displayName: 'Neighbour',
                inviteId: saved.code,
              );
              expect(joined.isNewAccount, isTrue);
              return joined.accountId;
            } on InvitationWrongException {
              return null;
            } on IdNotFoundException {
              return null;
            }
          }

          late final http.Response reply;
          late final String? account;
          switch (order) {
            case 'revoke first':
              reply = await revoke();
              account = await signup();
              expect(account, isNull);
            case 'signup first':
              account = await signup();
              expect(account, isNotNull);
              reply = await revoke();
            case 'concurrent':
              final both = await (revoke(), signup()).wait;
              reply = both.$1;
              account = both.$2;
          }
          for (var pass = 0; pass < 2; pass++) {
            await getIt<PhantomMergeCase>().runDue(
              leaseOwner: 'signup-forward',
              clock: DateTime.timestamp,
            );
          }
          final row = await saved.row();
          final edges = await edgesFor(share);
          if (account == null) {
            expectApplied(reply);
            expect(await signup(), isNull);
            expect(row['state'], 'lapsed');
            expect(row['forward_edge_id'], isNull);
            expect(edges, isEmpty);
          } else {
            refused(reply, code: 'not_found');
            expect(row['state'], 'delivered');
            expect(row['forward_edge_id'], edges.single['id']);
            expect(edges.single['recipient_id'], account);
            expect(edges.single['note'], savedNote);
          }
          final pending = await pendingItems(
            actor,
            share.id,
            privateValues: [saved.code],
          );
          expectPendingRows(pending, await appPending(share));
          if (account == null) {
            expect(pending.single['state'], 'lapsed');
          } else {
            expect(pending, isEmpty);
          }
        },
      );
    }
  },
  connections: 3,
  contactMatchHmacKeys: '1:signup-forward-test-key',
);
