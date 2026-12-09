import 'dart:convert';
import 'dart:io';

import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/invite_preview_controller.dart';
import 'package:tentura_server/domain/entity/invitation_entity.dart';
import 'package:tentura_server/domain/entity/user_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/env.dart';

import '../../domain/use_case/invitation_case_mocks.mocks.dart';
import '../../support/build_test_invitation_case.dart';
import '../../support/log_capture.dart';

void main() {
  late MockInvitationRepositoryPort invitationRepo;
  late InvitePreviewController controller;

  InvitePreviewController buildController({Duration? ttl}) {
    final env = Env(environment: Environment.test, invitationTTL: ttl);
    return InvitePreviewController(
      env,
      buildTestInvitationCase(
        invitationRepo: invitationRepo,
        userRepo: MockUserRepositoryPort(),
        beaconRepo: MockBeaconRepositoryPort(),
        friendshipLookup: MockVoteUserFriendshipLookupPort(),
        contactRepo: MockUserContactRepositoryPort(),
        env: env,
      ),
    );
  }

  setUp(() {
    invitationRepo = MockInvitationRepositoryPort();
    controller = buildController();
  });

  Request request({
    String code = 'Iabc',
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
  }) => Request(
    method,
    headers: headers,
    body: body,
    Uri.parse('http://localhost/api/v2/invite/$code/preview'),
    context: {
      'shelf_router/params': {'code': code},
    },
  );

  test(
    'invite previews use the configured TTL with no default expiry getter',
    () async {
      final preview = buildController(ttl: const Duration(days: 7));
      final now = DateTime.timestamp();
      for (final (code, age, phantom, status) in [
        ('Iordinary6d', 6, null, 'available'),
        ('Iordinary8d', 8, null, 'expired'),
        ('Ipersonal8d', 8, 'PH0123456789ab', 'available'),
      ]) {
        final created = now.subtract(Duration(days: age));
        when(invitationRepo.getById(invitationId: code)).thenAnswer(
          (_) async => InvitationEntity(
            id: code,
            issuer: const UserEntity(id: 'Uinviteowner'),
            createdAt: created,
            updatedAt: created,
            phantomId: phantom,
          ),
        );

        final response = await preview.handler(request(code: code));

        expect(response.statusCode, 200);
        expect(
          jsonDecode(await response.readAsString()),
          containsPair('codeStatus', status),
          reason: code,
        );
      }

      final longerTtl = buildController(ttl: const Duration(days: 9));
      final stillLive = await longerTtl.handler(request(code: 'Iordinary8d'));
      expect(stillLive.statusCode, 200);
      expect(
        jsonDecode(await stillLive.readAsString()),
        containsPair('codeStatus', 'available'),
      );

      final source = File(
        'lib/domain/entity/invitation_entity.dart',
      ).readAsStringSync();
      expect(
        RegExp(r'\bget\s+isExpired\b').hasMatch(source),
        isFalse,
        reason: 'All expiry decisions should take the configured TTL.',
      );
    },
  );

  test('400 without an invite code', () async {
    final r = await controller.handler(request(code: ''));
    expect(r.statusCode, 400);
    verifyZeroInteractions(invitationRepo);
  });

  test('200 with an invalid-code preview for an unknown code', () async {
    when(
      invitationRepo.getById(invitationId: anyNamed('invitationId')),
    ).thenAnswer((_) async => null);
    final log = LogCapture('InvitePreviewController');
    addTearDown(log.cancel);

    final r = await controller.handler(request());

    expect(r.statusCode, 200);
    expect(jsonDecode(await r.readAsString()), isA<Map<String, Object?>>());
    expect(log.records, isEmpty);
  });

  for (final method in ['GET', 'POST']) {
    for (final (label, hint, seconds) in [
      ('a two-second hint', const Duration(seconds: 2), '2'),
      ('no hint', null, '1'),
      ('a fractional hint', const Duration(milliseconds: 1250), '2'),
      ('a zero hint', Duration.zero, '1'),
    ]) {
      test(
        'preview admission refusal on $method with $label gives retry advice without a severe log',
        () async {
          when(invitationRepo.getById(invitationId: 'Iabc')).thenThrow(
            ConstellationException(
              constellationCode: ConstellationExceptionCode.retryLater,
              retryAfter: hint,
            ),
          );
          final log = LogCapture('InvitePreviewController');
          addTearDown(log.cancel);

          final response = await controller.handler(request(method: method));

          expect(
            (
              response.statusCode,
              response.headers['retry-after'],
              response.headers['cache-control'],
              log.records.where((r) => r.level >= Level.SEVERE).length,
            ),
            (503, seconds, 'no-store', 0),
          );
        },
      );
    }
  }

  for (final method in ['GET', 'POST']) {
    test(
      'preview unexpected fault on $method returns 500 and logs without request secrets',
      () async {
        final error = StateError('db down');
        when(
          invitationRepo.getById(invitationId: anyNamed('invitationId')),
        ).thenThrow(error);
        final log = LogCapture('InvitePreviewController');
        addTearDown(log.cancel);

        final r = await controller.handler(
          request(
            code: 'Iprivateinvite',
            method: method,
            body: '{"displayName":"Private Display Name"}',
            headers: {
              'cookie': '__Host-tentura_session=private-session-value',
              'authorization': 'Bearer private-bearer-value',
            },
          ),
        );

        expect(r.statusCode, 500);
        expect(await r.readAsString(), 'Internal Server Error');
        expect(log.records, hasLength(1));
        final record = log.records.single;
        expect(record.level, Level.SEVERE);
        expect(record.message, 'invite.preview failed');
        expect(record.error, same(error));
        expect(record.stackTrace, isNotNull);
        final logged = logRecordText(record);
        for (final secret in [
          'Iprivateinvite',
          'Private Display Name',
          'private-session-value',
          'private-bearer-value',
        ]) {
          expect(logged, isNot(contains(secret)));
        }
      },
    );
  }
}
