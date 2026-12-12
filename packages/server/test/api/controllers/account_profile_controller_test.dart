import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/account_profile_controller.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/entity/user_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/port/image_repository_port.dart';
import 'package:tentura_server/domain/port/task_repository_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/use_case/user_case.dart';
import 'package:tentura_server/domain/use_case/user_erasure_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/invalid_json_body.dart';
import '../../support/log_capture.dart';

final class _FakeUserRepository implements UserRepositoryPort {
  UserEntity user = const UserEntity(id: 'Uabc', displayName: 'ada lovelace');

  String? lastUpdatedDisplayName;

  Never Function()? fail;

  @override
  Future<UserEntity> getById(String id) async {
    fail?.call();
    return user;
  }

  @override
  Future<void> update({
    required String id,
    String? displayName,
    String? description,
    String? imageId,
    bool dropImage = false,
    bool setHandle = false,
    String? handle,
  }) async {
    fail?.call();
    lastUpdatedDisplayName = displayName;
    if (displayName != null) {
      user = UserEntity(id: user.id, displayName: displayName);
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _FakeImageRepository implements ImageRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _FakeTaskRepository implements TaskRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _FakeAccountErasure implements AccountErasureCase {
  @override
  Future<bool> deleteById({required String id}) async => true;
}

void main() {
  late AccountProfileController controller;
  late _FakeUserRepository userRepo;

  setUp(() {
    userRepo = _FakeUserRepository();
    final env = Env(environment: 'test');
    final userCase = UserCase(
      _FakeImageRepository(),
      userRepo,
      _FakeTaskRepository(),
      _FakeAccountErasure(),
      env: env,
      logger: Logger('AccountProfileControllerTest'),
    );
    controller = AccountProfileController.forTest(userCase);
  });

  Request request(
    String method, {
    String? accountId,
    Object? body,
    Map<String, String> headers = const {},
  }) => Request(
    method,
    Uri.parse('http://localhost/api/v2/accounts/me/profile'),
    body: body == null ? null : jsonEncode(body),
    headers: {
      ...headers,
      if (body != null) 'content-type': 'application/json',
    },
    context: accountId == null
        ? null
        : {kContextJwtKey: JwtEntity(sub: accountId)},
  );

  test(
    'profile admission refusal returns a retryable response without a severe log',
    () async {
      userRepo.fail = () => throw ConstellationException(
        constellationCode: ConstellationExceptionCode.retryLater,
        retryAfter: const Duration(seconds: 2),
      );
      final log = LogCapture('AccountProfileController');
      addTearDown(log.cancel);

      final res = await controller.get(request('GET', accountId: 'Uabc'));

      expect(
        (
          res.statusCode,
          res.headers['retry-after'],
          log.records.where((r) => r.level >= Level.SEVERE).length,
        ),
        (503, '2', 0),
      );
    },
  );

  group('GET', () {
    test('returns id and displayName for resolved account', () async {
      final res = await controller.get(request('GET', accountId: 'Uabc'));
      expect(res.statusCode, 200);
      final json = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      expect(json, {'id': 'Uabc', 'displayName': 'ada lovelace'});
    });

    test('401 without auth context', () async {
      final res = await controller.get(request('GET'));
      expect(res.statusCode, 401);
    });
  });

  group('PATCH', () {
    test('updates trimmed displayName', () async {
      final res = await controller.patch(
        request('PATCH', accountId: 'Uabc', body: {'displayName': ' Ada L. '}),
      );
      expect(res.statusCode, 200);
      final json = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      expect(json['displayName'], 'Ada L.');
      expect(userRepo.lastUpdatedDisplayName, 'Ada L.');
    });

    test('401 without auth context', () async {
      final res = await controller.patch(
        request('PATCH', body: {'displayName': 'Ada'}),
      );
      expect(res.statusCode, 401);
      expect(userRepo.lastUpdatedDisplayName, isNull);
    });

    test('400 on missing displayName', () async {
      final res = await controller.patch(
        request('PATCH', accountId: 'Uabc', body: <String, Object?>{}),
      );
      expect(res.statusCode, 400);
    });

    test('400 on non-string displayName', () async {
      final res = await controller.patch(
        request('PATCH', accountId: 'Uabc', body: {'displayName': 42}),
      );
      expect(res.statusCode, 400);
    });

    test('400 when too short after trim', () async {
      final res = await controller.patch(
        request('PATCH', accountId: 'Uabc', body: {'displayName': '  a  '}),
      );
      expect(res.statusCode, 400);
      expect(userRepo.lastUpdatedDisplayName, isNull);
    });

    test('400 when longer than $kTitleMaxLength chars', () async {
      final res = await controller.patch(
        request(
          'PATCH',
          accountId: 'Uabc',
          body: {'displayName': 'x' * (kTitleMaxLength + 1)},
        ),
      );
      expect(res.statusCode, 400);
    });

    kInvalidJsonBodies.forEach((name, rawBody) {
      test('400 invalid JSON body on $name', () async {
        final res = await controller.patch(
          Request(
            'PATCH',
            Uri.parse('http://localhost/api/v2/accounts/me/profile'),
            body: rawBody,
            headers: {'content-type': 'application/json'},
            context: {kContextJwtKey: const JwtEntity(sub: 'Uabc')},
          ),
        );
        await expectInvalidJsonBody400(res);
      });
    });
  });

  group('unexpected errors', () {
    const displayName = 'Grace Private Display Name';
    const session = '__Host-tentura_session=private-session-value';
    const authorization = 'Bearer private-bearer-value';

    for (final (method, logMessage) in [
      ('GET', 'profile.get failed'),
      ('PATCH', 'profile.patch failed'),
    ]) {
      test(
        'profile $method unexpected fault returns 500 and logs without request secrets',
        () async {
          final injectedFault = StateError('db down');
          userRepo.fail = () => throw injectedFault;
          final log = LogCapture('AccountProfileController');
          addTearDown(log.cancel);

          final req = request(
            method,
            accountId: 'Uabc',
            body: {'displayName': displayName},
            headers: {'cookie': session, 'authorization': authorization},
          );
          final res = await (method == 'GET'
              ? controller.get(req)
              : controller.patch(req));

          expect(res.statusCode, 500);
          expect(await res.readAsString(), 'Internal Server Error');
          expect(log.records, hasLength(1));
          final record = log.records.single;
          expect(record.level, Level.SEVERE);
          expect(record.message, logMessage);
          expect(record.error, same(injectedFault));
          expect(record.stackTrace, isNotNull);
          final logged = logRecordText(record);
          for (final secret in [
            displayName,
            'private-session-value',
            'private-bearer-value',
          ]) {
            expect(logged, isNot(contains(secret)));
          }
        },
      );
    }
  });
}
