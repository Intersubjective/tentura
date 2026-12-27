import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/auth_request_intent.dart';

import 'package:tentura_server/api/controllers/websocket/path_handler/websocket_path_entity_changes.dart';
import 'package:tentura_server/api/controllers/websocket/session/qa_realtime_socket_gate.dart';
import 'package:tentura_server/api/controllers/websocket/session/websocket_session_handler_base.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/beacon_room_co_participant_lookup_port.dart';
import 'package:tentura_server/domain/port/room_message_snapshot_lookup_port.dart';
import 'package:tentura_server/domain/port/vote_user_friendship_lookup_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/user_presence_case.dart';
import 'package:tentura_server/env.dart';

import '../../../client/test/support/quiet_forwards_contract.dart';
import 'forward_removal_harness.dart';
import 'quiet_forwards_harness.dart';
import 'quiet_forwards_probe.dart';

/// One quiet as the API tells it. A manual one is listed for each kind.
typedef ToldQuiet = ({
  String sender,
  int kind,
  String source,
  DateTime? endsAt,
});

List<ToldQuiet> _quiets(Object? row) {
  final quiet = row! as Map;
  final endsAt = switch (quiet[QuietWire.endsAt]) {
    final String text => DateTime.parse(text),
    _ => null,
  };
  if (endsAt != null) {
    expect(endsAt.isUtc, isTrue, reason: 'the end must name its offset');
  }
  return [
    for (final kind in switch (quiet[QuietWire.kind]) {
      null => const [kindRequest, kindPost],
      final Object only => [only as int],
    })
      (
        sender: quiet[QuietWire.senderId]! as String,
        kind: kind,
        source: quiet[QuietWire.source]! as String,
        endsAt: endsAt,
      ),
  ];
}

/// What the API tells one signed-in person about their quiet forwards.
@immutable
final class ToldQuietForwards {
  ToldQuietForwards._(Map<Object?, Object?> data)
    : offers = [
        for (final row
            in (data[QuietWire.offers]! as List).cast<Map<Object?, Object?>>())
          (
            id: row[QuietWire.offerId]! as String,
            sender: row[QuietWire.senderId]! as String,
            kind: row[QuietWire.kind]! as int,
          ),
      ]..sort((a, b) => '$a'.compareTo('$b')),
      quiets = [
        for (final row in data[QuietWire.quiets]! as List) ..._quiets(row),
      ]..sort((a, b) => '$a'.compareTo('$b'));

  final List<PendingOffer> offers;
  final List<ToldQuiet> quiets;

  List<(String, int)> get offered => [
    for (final offer in offers) (offer.sender, offer.kind),
  ];

  List<(String, int, String)> get quieted => [
    for (final quiet in quiets) (quiet.sender, quiet.kind, quiet.source),
  ];

  @override
  bool operator ==(Object other) =>
      other is ToldQuietForwards && '$other' == toString();

  @override
  int get hashCode => toString().hashCode;

  @override
  String toString() => 'offers $offers, quiets $quiets';
}

/// What one operation answered.
final class QuietAnswer {
  QuietAnswer(this.body, QuietCall call)
    : _row = (body['data'] as Map?)?[call.operation] as Map?;

  final Map<String, dynamic> body;
  final Map<Object?, Object?>? _row;

  bool get failed => body['errors'] != null;

  /// Carried out, now or by an identical earlier call.
  bool get applied => !failed && _row?[QuietWire.applied] == true;

  /// Understood, but the offer is no longer open or nothing was undone.
  bool get refused => !failed && _row?[QuietWire.applied] == false;

  /// The quiet an accepted offer led to.
  ToldQuiet? get quiet => switch (_row?[QuietWire.quiet]) {
    null => null,
    final row => _quiets(row).single,
  };

  String? get changeId => _row?[QuietWire.changeId] as String?;

  String? get errorCode => switch (body['errors']) {
    [{'extensions': {'code': final Object code}}, ...] => '$code',
    _ => null,
  };

  @override
  String toString() => jsonEncode(body);
}

/// The quiet-forwards operations of the production GraphQL endpoint, called
/// the way the app calls them. A null viewer is not signed in.
final class QuietForwardsApi {
  QuietForwardsApi(this._app);

  final ForwardRemovalHarness _app;

  Map<String, Map<String, Set<String>>>? _schema;

  /// Names of the arguments of every query and mutation in the schema.
  Future<Set<String>> arguments(QuietCall call) async {
    if (_schema == null) {
      final body = await _app.data(quietViewer, '''
{ __schema { queryType { fields { name args { name } } }
  mutationType { fields { name args { name } } } } }
''');
      _schema = {
        for (final root in ['queryType', 'mutationType'])
          root: {
            for (final field
                in (((body['__schema'] as Map)[root] as Map)['fields'] as List)
                    .cast<Map<Object?, Object?>>())
              field['name']! as String: {
                for (final argument in (field['args'] as List?) ?? const [])
                  (argument as Map)['name']! as String,
              },
          },
      };
    }
    final root = call == QuietWire.read ? 'queryType' : 'mutationType';
    final found = _schema![root]![call.operation];
    // A refusal must come from the operation, never from its absence.
    expect(
      found,
      isNotNull,
      reason: 'the server has no ${call.operation} operation yet',
    );
    return found!;
  }

  Future<QuietAnswer> call(QuietCall call, String? viewer, [String? id]) async {
    await arguments(call);
    return QuietAnswer(
      await _app.post(viewer, QuietWire.text(call, id)),
      call,
    );
  }

  /// [call] in the session of the signed-in person [accessToken] belongs to.
  Future<QuietAnswer> callIn(
    String accessToken,
    QuietCall call, [
    String? id,
  ]) async {
    await arguments(call);
    return QuietAnswer(
      await _app.postIn(accessToken, QuietWire.text(call, id)),
      call,
    );
  }

  Future<ToldQuietForwards> read([String viewer = quietViewer]) async {
    final answer = await call(QuietWire.read, viewer);
    expect(answer.failed, isFalse, reason: '$answer');
    return ToldQuietForwards._(answer._row!);
  }

  Future<QuietAnswer> accept(String offerId, {String? as = quietViewer}) =>
      call(QuietWire.accept, as, offerId);

  Future<QuietAnswer> decline(String offerId, {String? as = quietViewer}) =>
      call(QuietWire.decline, as, offerId);

  Future<QuietAnswer> quietManually(
    String senderId, {
    String? as = quietViewer,
  }) => call(QuietWire.quietManually, as, senderId);

  Future<QuietAnswer> undoManual(String changeId, {String? as = quietViewer}) =>
      call(QuietWire.undoManual, as, changeId);

  Future<QuietAnswer> showAsUsual(
    String senderId, {
    String? as = quietViewer,
  }) => call(QuietWire.showAsUsual, as, senderId);

  /// Quiets [senderId] by hand and returns the identity of that change.
  Future<String> quieted(String senderId) async {
    final answer = await quietManually(senderId);
    expect(answer.failed, isFalse, reason: '$answer');
    expect(answer.changeId, isNotEmpty, reason: '$answer');
    return answer.changeId!;
  }
}

/// The open sockets of several people on one server with its own settings.
final class QuietSessions {
  QuietSessions() : _server = _Sockets();

  final _Sockets _server;

  Future<List<Object?> Function()> open(String userId) async {
    final session = _RecordingSession();
    await _server.onAuth(session, {
      'intent': AuthRequestIntent.cnameSignIn,
      'client_version': kDefaultMinClientVersion,
      'token': getIt<AuthCase>().issueAccessToken(userId).rawToken,
    });
    return () => [
      for (final sent in session.sent)
        if (jsonDecode(sent! as String) case final Map<String, dynamic> frame)
          if (frame['path'] == 'entity_changes') frame,
    ];
  }

  Future<void> deliver(Map<String, dynamic> hint) =>
      _server.fanOutEntityChange(hint);

  void close() => _server
    ..cancelPendingPresenceWrites()
    ..disposeEntityChanges();
}

final class _Sockets extends WebsocketSessionHandlerBase
    with WebsocketPathEntityChanges {
  _Sockets()
    : super(
        getIt<Env>(),
        Logger('QuietSessions'),
        getIt<AuthCase>(),
        getIt<UserPresenceCase>(),
        getIt<VoteUserFriendshipLookupPort>(),
        getIt<BeaconRoomCoParticipantLookupPort>(),
        getIt<RoomMessageSnapshotLookupPort>(),
        QaRealtimeSocketGate(),
      );
}

final class _RecordingSession extends WebSocketSession {
  final sent = <Object?>[];

  @override
  void send(Object? data) => sent.add(data);
}
