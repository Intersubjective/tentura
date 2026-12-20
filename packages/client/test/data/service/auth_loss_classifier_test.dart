import 'dart:async';

import 'package:ferry/ferry.dart' show ResponseFormatException, ServerException;
import 'package:gql_exec/gql_exec.dart';
import 'package:test/test.dart';

import 'package:tentura/data/service/remote_api_client/auth_loss_classifier.dart';
import 'package:tentura/data/service/remote_api_client/exception.dart';
import 'package:tentura/data/service/remote_api_client/session_fetch.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/exception/server_exception.dart'
    hide ServerException;
import 'package:tentura/features/auth/domain/exception.dart';
import 'package:tentura/features/beacon_plan/domain/exception/beacon_plan_exceptions.dart';
import 'package:tentura/features/beacon_threads/domain/exception/baton_exceptions.dart';
import 'package:tentura/features/constellation/domain/exception.dart';

void main() {
  group('mapRemoteFailure', () {
    test('GraphQL error surfaces the server message, not "no internet"', () {
      final mapped = mapRemoteFailure(
        const [GraphQLError(message: 'Contact name must be 3–32 characters')],
      );
      expect(mapped, isA<RemoteApiException>());
      expect(
        (mapped as RemoteApiException).toEn,
        'Contact name must be 3–32 characters',
      );
    });

    test('single GraphQL error also surfaces its message', () {
      final mapped = mapRemoteFailure(
        const GraphQLError(
          message: "field 'addressee_name' not found in type: 'invitation'",
        ),
      );
      expect(mapped, isA<RemoteApiException>());
      expect(
        (mapped as RemoteApiException).toEn,
        "field 'addressee_name' not found in type: 'invitation'",
      );
    });

    test('GraphQL error with blank message maps to UnknownException', () {
      final mapped = mapRemoteFailure(const [GraphQLError(message: '  ')]);
      expect(mapped, isA<UnknownException>());
    });

    test('jwt-flavored GraphQL error still maps to auth loss', () {
      final mapped = mapRemoteFailure(
        const [GraphQLError(message: 'Could not verify JWT: JWTExpired')],
      );
      expect(mapped, isA<AuthSessionLostException>());
    });

    test('transport-level failures keep the no-internet mapping', () {
      final mapped = mapRemoteFailure(Exception('SocketException: refused'));
      expect(mapped, isA<ConnectionUplinkException>());
    });

    test('a request timeout maps to a timeout, never to no-internet', () {
      final mapped = mapRemoteFailure(
        TimeoutException(
          'GraphQL request timed out',
          const Duration(seconds: 15),
        ),
      );
      expect(mapped, isA<RequestTimeoutException>());
      expect(mapped, isNot(isA<ConnectionUplinkException>()));
    });

    test('a timeout wrapped by the link layer is still a timeout', () {
      final mapped = mapRemoteFailure(
        ServerException(
          originalException: TimeoutException('GraphQL request timed out'),
        ),
      );
      expect(mapped, isA<RequestTimeoutException>());
    });

    test('an OS connect timeout is still a connection failure', () {
      final mapped = mapRemoteFailure(
        Exception('SocketException: Connection timed out'),
      );
      expect(mapped, isA<ConnectionUplinkException>());
    });

    test('web fetch failures keep the no-internet mapping', () {
      final mapped = mapRemoteFailure(
        Exception('ClientException: Failed to fetch'),
      );
      expect(mapped, isA<ConnectionUplinkException>());
    });

    test(
      'a non-connectivity StateError surfaces its text, not "no internet"',
      () {
        final mapped = mapRemoteFailure(StateError('No element'));
        expect(mapped, isA<RemoteApiException>());
        expect((mapped as RemoteApiException).toEn, contains('No element'));
      },
    );

    test('an unrecognized error surfaces its text, not "no internet"', () {
      final mapped = mapRemoteFailure(Exception('Deserialization failed: foo'));
      expect(mapped, isA<RemoteApiException>());
      expect(
        (mapped as RemoteApiException).toEn,
        contains('Deserialization failed'),
      );
    });

    test(
      'ServerException with GraphQL errors surfaces them, not "no internet"',
      () {
        final mapped = mapRemoteFailure(
          const ServerException(
            statusCode: 400,
            parsedResponse: Response(
              response: {},
              errors: [
                GraphQLError(
                  message:
                      "field 'addressee_name' not found in type: 'invitation'",
                ),
              ],
            ),
          ),
        );
        expect(mapped, isA<RemoteApiException>());
        expect(
          (mapped as RemoteApiException).toEn,
          contains("field 'addressee_name' not found"),
        );
        expect(mapped.toEn, contains('HTTP 400'));
      },
    );

    test('ServerException with auth-loss GraphQL error maps to auth loss', () {
      final mapped = mapRemoteFailure(
        const ServerException(
          statusCode: 400,
          parsedResponse: Response(
            response: {},
            errors: [GraphQLError(message: 'Could not verify JWT: JWTExpired')],
          ),
        ),
      );
      expect(mapped, isA<AuthSessionLostException>());
    });

    test('ServerException with only a status code surfaces the status', () {
      final mapped = mapRemoteFailure(
        const ServerException(statusCode: 502),
      );
      expect(mapped, isA<RemoteApiException>());
      expect((mapped as RemoteApiException).toEn, contains('502'));
    });

    test('ServerException with 401 status maps to auth loss', () {
      final mapped = mapRemoteFailure(
        const ServerException(statusCode: 401),
      );
      expect(mapped, isA<AuthSessionLostException>());
    });

    test(
      'ServerException from a socket failure keeps the no-internet mapping',
      () {
        final mapped = mapRemoteFailure(
          ServerException(
            originalException: Exception('SocketException: refused'),
          ),
        );
        expect(mapped, isA<ConnectionUplinkException>());
      },
    );

    test(
      'ServerException re-wrapping a RemoteApiException surfaces its message',
      () {
        // Reproduces the real bug: ErrorLink throws RemoteApiException for a
        // GraphQL error, and ferry re-wraps it as a ServerException with a null
        // parsedResponse. The original message must survive, not the wrapper's
        // toString().
        final mapped = mapRemoteFailure(
          const ServerException(
            originalException: RemoteApiException(
              "Invalid argument (value): Unsupported type: Instance of 'PgDateTime'",
            ),
          ),
        );
        expect(mapped, isA<RemoteApiException>());
        expect(
          (mapped as RemoteApiException).toEn,
          contains("Unsupported type: Instance of 'PgDateTime'"),
        );
      },
    );

    test('unparseable response body surfaces a malformed-response message', () {
      final mapped = mapRemoteFailure(
        const ResponseFormatException(
          originalException: FormatException('Unexpected <'),
        ),
      );
      expect(mapped, isA<RemoteApiException>());
      expect(
        (mapped as RemoteApiException).toEn,
        contains('Malformed server response'),
      );
    });

    test('typed empty HTTP body on 200 maps to connectivity loss', () {
      final mapped = mapRemoteFailure(const HttpResponseEmptyException(200));
      expect(mapped, isA<ConnectionUplinkException>());
      expect(isTransientRemoteFailure(mapped), isTrue);
    });

    test('typed empty HTTP body on 401 still maps to auth loss', () {
      expect(
        mapRemoteFailure(const HttpResponseEmptyException(401)),
        isA<AuthSessionLostException>(),
      );
    });

    test('typed empty HTTP body on 502 preserves the HTTP status', () {
      final mapped = mapRemoteFailure(const HttpResponseEmptyException(502));
      expect(mapped, isA<ServerStatusException>());
      expect((mapped as ServerStatusException).statusCode, 502);
      expect(mapped, isNot(isA<ConnectionUplinkException>()));
      expect(isTransientRemoteFailure(mapped), isTrue);
    });

    test(
      'typed empty HTTP body on 500 is server status, not no-internet (#1505)',
      () {
        final mapped = mapRemoteFailure(const HttpResponseEmptyException(500));
        expect(mapped, isA<ServerStatusException>());
        expect((mapped as ServerStatusException).statusCode, 500);
        expect(mapped, isNot(isA<ConnectionUplinkException>()));
      },
    );

    test('500 response with a GraphQL error body is not connectivity loss', () {
      final mapped = mapRemoteFailure(
        const [
          GraphQLError(message: 'internal fault'),
        ],
      );
      expect(mapped, isA<RemoteApiException>());
      expect(mapped, isNot(isA<ConnectionUplinkException>()));
    });

    test(
      'zero-byte JSON decode failure maps to connectivity, not malformed text',
      () {
        final mapped = mapRemoteFailure(
          const ResponseFormatException(
            originalException: FormatException(
              'Unexpected end of input (at character 1)',
              '',
              0,
            ),
          ),
        );
        expect(mapped, isA<ConnectionUplinkException>());
      },
    );
  });

  group('mapRemoteFailure — auth-loss shapes', () {
    test('GraphQL extensions code invalid-jwt maps to auth loss', () {
      final mapped = mapRemoteFailure(
        const GraphQLError(
          message: 'JWT invalid',
          extensions: {'code': 'invalid-jwt'},
        ),
      );
      expect(mapped, isA<AuthSessionLostException>());
    });

    test('GraphQL extensions code invalid_jwt maps to auth loss', () {
      final mapped = mapRemoteFailure(
        const GraphQLError(
          message: 'JWT invalid',
          extensions: {'code': 'invalid_jwt'},
        ),
      );
      expect(mapped, isA<AuthSessionLostException>());
    });

    test('GraphQL message containing invalid-jwt maps to auth loss', () {
      final mapped = mapRemoteFailure(
        const GraphQLError(message: 'invalid-jwt: token expired'),
      );
      expect(mapped, isA<AuthSessionLostException>());
    });

    test(
      'auth-loss GraphQL error in a list takes precedence over later errors',
      () {
        final mapped = mapRemoteFailure(
          const [
            GraphQLError(message: 'Contact name must be 3–32 characters'),
            GraphQLError(message: 'Could not verify JWT: JWTExpired'),
          ],
        );
        expect(mapped, isA<AuthSessionLostException>());
      },
    );

    test('raw exception text with jwt markers maps to auth loss', () {
      for (final message in [
        'invalid-jwt',
        'invalid jwt',
        'JWTExpired',
        'Could not verify JWT: signature mismatch',
      ]) {
        expect(
          mapRemoteFailure(Exception(message)),
          isA<AuthSessionLostException>(),
          reason: message,
        );
      }
    });

    test('ServerException HTTP 403 maps to auth loss', () {
      final mapped = mapRemoteFailure(
        const ServerException(statusCode: 403),
      );
      expect(mapped, isA<AuthSessionLostException>());
    });

    test('SessionHttpException 401/403 maps to auth loss', () {
      expect(
        mapRemoteFailure(SessionHttpException(401)),
        isA<AuthSessionLostException>(),
      );
      expect(
        mapRemoteFailure(SessionHttpException(403)),
        isA<AuthSessionLostException>(),
      );
    });

    test('SessionHttpException other status maps to ServerStatusException', () {
      final mapped = mapRemoteFailure(SessionHttpException(502));
      expect(mapped, isA<ServerStatusException>());
      expect((mapped as ServerStatusException).statusCode, 502);
    });

    test('ServerStatusException 401 maps to auth loss', () {
      expect(
        mapRemoteFailure(const ServerStatusException(401)),
        isA<AuthSessionLostException>(),
      );
    });

    test('ServerStatusException 403 stays a resource error', () {
      final mapped = mapRemoteFailure(const ServerStatusException(403));
      expect(mapped, isA<ServerStatusException>());
      expect((mapped as ServerStatusException).statusCode, 403);
    });

    test('authentication failures from the link layer map to auth loss', () {
      expect(
        mapRemoteFailure(const AuthenticationNoKeyException()),
        isA<AuthSessionLostException>(),
      );
      expect(
        mapRemoteFailure(const AuthenticationFailedException()),
        isA<AuthSessionLostException>(),
      );
    });
  });

  group('mapRemoteFailure — pass-through', () {
    const typedFailures = <Exception>[
      PlanNotEditableException(),
      BatonNotFoundException(),
      BatonNotAuthorException(),
      BatonNotCandidateException(),
      BatonNotCollectingException(),
      BatonInvalidCandidatesException(),
      BatonAlreadyActiveException(),
      BatonTakerNotAvailableException(),
      BatonMessageNotEligibleException(),
      ConstellationInvalidTargetException(),
      ConstellationInvalidCoordinatesException(),
      ConstellationUnsupportedCoordinateSpaceException(),
      ConstellationTargetUnavailableException(),
    ];
    for (final original in typedFailures) {
      test('${original.runtimeType} passes through unchanged', () {
        expect(mapRemoteFailure(original), same(original));
        expect(
          mapRemoteFailure(ServerException(originalException: original)),
          same(original),
        );
      });
    }

    test('already-classified auth exceptions pass through unchanged', () {
      const authLost = AuthSessionLostException();
      const authRejected = SessionAuthRejectedException();
      expect(mapRemoteFailure(authLost), same(authLost));
      expect(mapRemoteFailure(authRejected), same(authRejected));
    });

    test('an already-classified domain exception passes through unchanged', () {
      const original = ConnectionUplinkException();
      expect(mapRemoteFailure(original), same(original));
    });
  });

  group('isRemoteRefusal', () {
    test('a GraphQL error the server answered with is a refusal', () {
      final mapped = mapRemoteFailure([
        const GraphQLError(message: 'Only a helper with an offer'),
      ]);
      expect(isRemoteRefusal(mapped), isTrue);
    });

    test('a status without a GraphQL body or a bad body is not', () {
      final status = mapRemoteFailure(
        const ServerException(statusCode: 503),
      );
      final malformed = mapRemoteFailure(
        const ResponseFormatException(originalException: 'not json'),
      );
      expect(status, isA<RemoteApiException>());
      expect(isRemoteRefusal(status), isFalse);
      expect(malformed, isA<RemoteApiException>());
      expect(isRemoteRefusal(malformed), isFalse);
      expect(isRemoteRefusal(const ConnectionUplinkException()), isFalse);
    });

    // #593 review: unmapped database errors and pool timeouts answer HTTP
    // 200 with the server's internal-fault code; a resend can succeed.
    test("the server's internal fault is not a refusal", () {
      final mapped = mapRemoteFailure([
        const GraphQLError(
          message: 'Something went wrong on the server. Please try again.',
          extensions: {'code': '1000', 'path': ''},
        ),
      ]);
      expect(mapped, isA<RemoteApiException>());
      expect(isRemoteRefusal(mapped), isFalse);
    });

    test("the server's explicit rejection with a code is a refusal", () {
      final mapped = mapRemoteFailure([
        const GraphQLError(
          message: 'Only a helper with an offer on this request',
          extensions: {'code': '1102', 'path': ''},
        ),
      ]);
      expect(isRemoteRefusal(mapped), isTrue);
    });
  });
}
