import 'dart:isolate';

import 'package:get_it/get_it.dart';
import 'package:injectable/injectable.dart';

import '../env.dart';
import '../data/service/query_encoder_adapters.dart';
import '../data/service/shared_query_encoder.dart';
import '../domain/port/attention_ack_port.dart';
import '../domain/port/attention_query_port.dart';
import '../domain/port/query_encoder_port.dart';
import '../domain/port/semantic_search_status_port.dart';
import 'di.config.dart';

final getIt = GetIt.instance;

/// [encoder] is the port of the process-wide query encoder. Without one, search
/// by meaning is off in this isolate.
//
// Injectable 3.1 compares optional nullable constructor parameters against
// non-null registrations with nullability intact, then reports false missing-
// dependency warnings even though it emits the correct `gh<T>()` wiring. The
// type-based ignore has the same nullability bug, so scope the workaround to
// the dependency type source libraries (matched on `package:$path` prefix).
@InjectableInit(
  ignoreUnregisteredTypes: [
    Env,
    AttentionAckPort,
    AttentionQueryPort,
    QueryEncoderPort,
    SemanticSearchStatusPort,
  ],
  ignoreUnregisteredTypesInPackages: [
    'tentura_server/domain/use_case/attention_intent_case.dart',
    'tentura_server/domain/use_case/transactional_attention_case.dart',
    'tentura_server/domain/port/attention_query_port.dart',
    'tentura_server/domain/port/attention_ack_port.dart',
    'tentura_server/domain/port/attention_dispatch_port.dart',
    'tentura_server/domain/port/witness_window_port.dart',
  ],
)
Future<GetIt> configureDependencies(Env env, {SendPort? encoder}) async {
  getIt.registerSingleton(env);
  if (encoder == null) {
    getIt
      ..registerSingleton<QueryEncoderPort>(const UnavailableQueryEncoder())
      ..registerSingleton<SemanticSearchStatusPort>(
        const DisabledSemanticSearchStatus(),
      );
  } else {
    final shared = SharedQueryEncoder(encoder);
    getIt
      ..registerSingleton<QueryEncoderPort>(shared)
      ..registerSingleton<SemanticSearchStatusPort>(shared);
  }
  return getIt.init(environment: env.environment);
}
