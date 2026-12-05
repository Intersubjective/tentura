import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/invitation/ui/bloc/accept_invite_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';

import '../../data/service/_session_account_test_harness.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

const _code = 'I806d29daebbe';
const _unavailable = "This invite isn't available.";

void main() {
  test('a refused invite has the same snackbar at preview and acceptance', () {
    final requests = <(String, String)>[];
    return http.runWithClient(
      () async {
        final remote = testRealtimeClient();
        addTearDown(remote.close);
        final repository = InvitationRepository(remote);
        addTearDown(repository.dispose);
        await remote.setSessionAuth();

        final effects = FakeUiEffectPort();
        final navigation = PostJoinNavigationCubit();
        final cubit = AcceptInviteCubit(repository, effects, navigation);
        addTearDown(cubit.close);

        List<String> messages() => [
          for (final effect in effects.emitted.whereType<ShowMessage>())
            effect.message.toEn,
        ];

        await cubit.start(_code);
        expect(messages(), [_unavailable]);

        effects.clear();
        await cubit.confirmAccept();
        expect(requests, [
          ('GET', '/api/v2/invite/$_code/preview'),
          ('POST', '/api/v2/invite/$_code/accept-as-existing'),
        ]);
        expect(messages(), [_unavailable]);
      },
      () => MockClient((request) async {
        final path = request.url.path;
        if (path == '/api/v2/session/access-token') {
          return _json(200, {
            'subject': 'Uviewer000001',
            'access_token': 'test-token',
            'expires_in': 3600,
          });
        }
        expect(request.headers['Authorization'], 'Bearer test-token');
        requests.add((request.method, path));
        // These are the wire status and preview fields the server returns
        // for a signed-in caller blocked with the issuer.
        if (path.endsWith('/preview')) {
          return _json(200, {
            'codeStatus': 'invalid',
            'callerStatus': 'anonymous',
            'suggestedAction': 'invalid',
            'inviter': null,
          });
        }
        return _json(404, {'error': 'Invite not found'});
      }),
    );
  });
}

http.Response _json(int status, Map<String, Object?> body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);
