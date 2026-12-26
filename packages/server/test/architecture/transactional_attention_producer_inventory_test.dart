import 'dart:io';

import 'package:test/test.dart';

void main() {
  const migratedProducers = <String, List<String>>{
    'auth_case.dart': ['runAction(', '.inviteAccepted(', '.mutualConnectionFormed('],
    'credential_auth_case.dart': [
      'runAction(',
      '.inviteAccepted(',
      '.mutualConnectionFormed(',
    ],
    'invitation_case.dart': [
      'runAction(',
      '.inviteAccepted(',
      '.mutualConnectionFormed(',
    ],
    'help_offer_case.dart': [
      'runAction<',
      '.helpOfferSubmitted(',
      '.helpWithdrawn(',
    ],
    'forward_case.dart': ['runAction(', '.relayReceived('],
    'coordination_case.dart': [
      'runAction(',
      '.offerAccepted(',
      '.offerDeclined(',
      '.offerRemoved(',
      '.commitmentReleased(',
    ],
    'beacon_room_case.dart': [
      'runAction<',
      '.helpOfferSubmitted(',
      '.coordinationChanged(',
    ],
  };

  const legacyMethods = <String>[
    '.notifyBlockerOpened(',
    '.notifyBlockerResolved(',
    '.notifyForwardReceived(',
    '.notifyHelpOfferToAuthor(',
    '.notifyHelpOfferedToModerators(',
    '.notifyCommitmentDeclined(',
    '.notifyCommitmentRemoved(',
    '.notifyHelpWithdrawn(',
    '.notifyNeedsMe(',
    '.notifyPlanUpdatedToRoom(',
    '.notifyPromiseMade(',
    '.notifyReviewOpened(',
    '.notifyRoomAdmitted(',
    '.notifyStaleRemind(',
    '.notifyInviteAccepted(',
  ];

  const newProducerTokens = <String, List<String>>{
    'beacon_room_case.dart': [
      'runAction<',
      '.roomMessagePosted(',
    ],
    'beacon_case.dart': [
      'runAction(',
      '.requestStatusChanged(',
      '_lifecycleEffects.recordEligibleSourceTransition(',
    ],
    'coordination_case.dart': [
      'runAction(',
      '.requestStatusChanged(',
    ],
    'user_trust_edge_case.dart': [
      'runAction<',
      '.mutualConnectionFormed(',
    ],
  };

  test('every existing producer records through transactional attention', () {
    for (final entry in migratedProducers.entries) {
      final source = File(
        'lib/domain/use_case/${entry.key}',
      ).readAsStringSync();
      for (final requiredToken in entry.value) {
        expect(
          source,
          contains(requiredToken),
          reason: '${entry.key} must contain $requiredToken',
        );
      }
      expect(
        source,
        isNot(contains('unawaited(')),
        reason: '${entry.key} must not detach receipt creation',
      );
    }
  });

  test('legacy notification calls cannot re-enter domain use cases', () {
    final sources = Directory('lib/domain/use_case')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));

    for (final source in sources) {
      final contents = source.readAsStringSync();
      for (final method in legacyMethods) {
        expect(
          contents,
          isNot(contains(method)),
          reason: '${source.path} still calls legacy $method',
        );
      }
    }
  });

  test(
    'every T-05 producer unconditionally records a typed intent in a transaction',
    () {
      for (final entry in newProducerTokens.entries) {
        final source = File(
          'lib/domain/use_case/${entry.key}',
        ).readAsStringSync();
        for (final token in entry.value) {
          expect(
            source,
            contains(token),
            reason: '${entry.key} missing $token',
          );
        }
        expect(source, isNot(contains('unawaited(')));
      }
    },
  );

  test(
    'all interactive and time-driven status transition sites are covered',
    () {
      const expectedIntentSites = <String, int>{
        'beacon_case.dart': 2,
        'coordination_case.dart': 1,
      };

      for (final entry in expectedIntentSites.entries) {
        final source = File(
          'lib/domain/use_case/${entry.key}',
        ).readAsStringSync();
        expect(
          RegExp(r'\.requestStatusChanged\(').allMatches(source),
          hasLength(entry.value),
          reason: '${entry.key} status producer inventory drifted',
        );
      }

      final worker = File(
        'lib/domain/use_case/task_worker_case.dart',
      ).readAsStringSync();
      expect(worker, contains('_closureFinalizeSweep'));
    },
  );

  test('ContactCase remains deliberately non-producing', () {
    final source = File(
      'lib/domain/use_case/contact_case.dart',
    ).readAsStringSync();

    expect(source, isNot(contains('AttentionIntentCase')));
    expect(source, isNot(contains('TransactionalAttentionCase')));
    expect(source, isNot(contains('NotificationPort')));
  });

  // Every place that can put a forward edge into the database or announce one,
  // and what the edge is: an ordinary forward, or the delivery of an author
  // invitation. A new place has to be classified here before it ships.
  group('forward edge inventory', () {
    const ordinary = 'ordinary forward';
    const invitation = 'author invitation';

    /// Source files under lib/ with the number of matches in each, without
    /// generated code and migrations that already ran.
    Map<String, int> sites(RegExp pattern) => {
      for (final file
          in Directory('lib')
              .listSync(recursive: true)
              .whereType<File>()
              .where(
                (f) =>
                    f.path.endsWith('.dart') &&
                    !f.path.endsWith('.g.dart') &&
                    !f.path.contains('/database/migration/'),
              ))
        if (pattern.allMatches(file.readAsStringSync()).length case final n
            when n > 0)
          file.path: n,
    };

    test('every insertion of a forward edge is listed', () {
      expect(
        sites(
          RegExp(
            r'INSERT\s+INTO\s+(?:public\.)?"?beacon_forward_edge\b'
            r'|\.into\(\s*\w+\.beaconForwardEdges\s*\)'
            r'|beaconForwardEdges\s*\.(?:create|bulkCreate)\(',
            caseSensitive: false,
          ),
        ),
        {
          // createBatch and create: the caller says what the edge is.
          'lib/data/repository/forward_edge_repository.dart': 2,
          // A consumed beacon-link invitation: an ordinary forward.
          'lib/data/repository/user_repository.dart': 1,
        },
      );
    });

    test('every use case that creates forward edges is classified', () {
      const callers = {
        'lib/domain/use_case/forward_case.dart': ordinary,
        'lib/domain/use_case/author_invite_case.dart': invitation,
        'lib/domain/use_case/post_bud_case.dart': invitation,
      };
      expect(
        sites(
          RegExp(r'forwardEdge\w*\s*\.create\w*\(', caseSensitive: false),
        ).keys.toSet(),
        callers.keys.toSet(),
      );
    });

    test('every relayReceived producer announces an ordinary forward', () {
      expect(sites(RegExp(r'\.\s*relayReceived\(')), {
        // A forward somebody made.
        'lib/domain/use_case/forward_case.dart': 1,
        // A beacon-link invitation consumed at registration, at credential
        // sign-up and by an existing account.
        'lib/domain/use_case/auth_case.dart': 1,
        'lib/domain/use_case/credential_auth_case.dart': 1,
        'lib/domain/use_case/invitation_case.dart': 1,
      });
      for (final file in ['author_invite_case.dart', 'post_bud_case.dart']) {
        expect(
          File('lib/domain/use_case/$file').readAsStringSync(),
          contains('.authorInviteReceived('),
          reason: '$file announces an invitation, not a forward',
        );
      }
    });
  });
}
