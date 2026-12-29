import 'dart:async';
import 'package:ferry/ferry.dart' show DataSource, OperationResponse;
import 'package:injectable/injectable.dart';

import 'package:tentura/env.dart';

import 'network_reachability.dart';
import 'remote_api_client/auth_loss_classifier.dart';
import 'remote_api_client/auth_remote_client.dart';
import 'remote_api_client/exception.dart';
import 'remote_api_client/remote_api_client_web.dart';
import 'remote_api_client/remote_api_client_ws.dart';
import 'remote_api_client/realtime_socket.dart';

export 'package:ferry/ferry.dart'
    show DataSource, FetchPolicy, OperationRequest, OperationResponse;
export 'package:gql_exec/gql_exec.dart' show Context, HttpLinkHeaders;
export 'package:web_socket_client/src/connection_state.dart';

export 'remote_api_client/auth_link.dart' show AuthHeaderMode, HttpAuthHeaders;
export 'remote_api_client/remote_api_client_base.dart';
export 'remote_api_client/realtime_socket.dart';
export 'package:tentura_root/domain/enums.dart' show WebSocketState;

@singleton
final class RemoteApiService extends RemoteApiClient
    with RemoteApiClientWs
    implements AuthRemoteClient {
  RemoteApiService(
    Env env,
    this.realtimeSocketFactory, {
    super.reachability,
  }) : wsPingInterval = env.wsPingInterval,
       wsEndpointUrl = kWsServerName + kPathWebSocketEndpoint,
       super(
         userAgent: kUserAgent,
         apiEndpointUrl: kServerName + kPathGraphQLEndpoint,
         apiEndpointUrlV2: kServerName + kPathGraphQLEndpointV2,
         requestTimeout: const Duration(seconds: kRequestTimeout),
         authJwtExpiresIn: const Duration(seconds: kAuthJwtExpiresIn),
       ) {
    _reachabilityOnlineSub = reachability?.onlineChanges
        .where((online) => online)
        .listen((_) => checkRealtimeNow());
  }

  StreamSubscription<bool>? _reachabilityOnlineSub;

  /// The app's instance, reporting reachability to the offline banner (#513).
  @factoryMethod
  RemoteApiService.withReachability(
    Env env,
    RealtimeSocketFactory realtimeSocketFactory,
    NetworkReachability reachability,
  ) : this(env, realtimeSocketFactory, reachability: reachability);

  @override
  final String wsEndpointUrl;

  @override
  final Duration wsPingInterval;

  @override
  final RealtimeSocketFactory realtimeSocketFactory;

  @override
  void onRealtimeServerReached() => reachability?.reportSuccess();

  @override
  @disposeMethod
  Future<void> close() async {
    // This broadcast stream detaches synchronously and has no cleanup to
    // await. Its completed root-zone future would strand the rest of close()
    // after a widget test has drained its fake microtasks.
    unawaited(_reachabilityOnlineSub?.cancel());
    await super.close();
  }
}

/// Standard response unwrapper: throws on errors or missing data.
extension ErrorHandler<TData, TVars> on OperationResponse<TData, TVars> {
  TData dataOrThrow({String? label}) {
    if (hasErrors) {
      throw mapRemoteFailure(linkException ?? graphqlErrors);
    }
    if (data == null) {
      throw GraphQLNoDataException(label: label);
    }

    return data!;
  }
}

/// Awaits the authoritative response consumed by request repositories.
extension LinkResponse<TData, TVars>
    on Stream<OperationResponse<TData, TVars>> {
  Future<OperationResponse<TData, TVars>> firstLinkResponse({
    required String label,
  }) => firstWhere(
    // Ferry reports typed-link failures (including decoding invalid response
    // data) with DataSource.None. They are terminal answers, not cache data
    // to skip while waiting for a Link response that will never arrive.
    (response) =>
        response.dataSource == DataSource.Link ||
        (response.dataSource == DataSource.None &&
            response.linkException != null),
    orElse: () => throw GraphQLNoDataException(label: label),
  );
}
