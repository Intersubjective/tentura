import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';
import 'package:blurhash_shader/blurhash_shader.dart';

import '../boot_step.dart';
import '../sentry/sentry_init.dart';
import '../sentry/sentry_log_bridge.dart';
import '../../env.dart';
import '../../features/constellation/domain/use_case/constellation_field_hide_case.dart';
import '../../features/auth/domain/use_case/auth_case.dart';
import '../../features/people_tags/domain/use_case/people_tags_case.dart';
import 'di_current.config.dart';

@InjectableInit()
Future<GetIt> configureDependencies() async {
  await bootStep('blurhash_shader', BlurHash.loadShader);
  const envName = String.fromEnvironment('ENV', defaultValue: 'dev');
  final injectableEnv = switch (envName) {
    'test' => Environment.test,
    'prod' => Environment.prod,
    _ => Environment.dev,
  };
  final getIt = await bootStep(
    'get_it_init',
    () => GetIt.I.init(environment: injectableEnv),
  );
  getIt<PeopleTagsCase>().bindAccountChanges(
    getIt<AuthCase>().currentAccountChanges(),
  );
  // Hydrate personal exclusions with the session, not the first Field lease.
  getIt<ConstellationFieldHideCase>();
  final env = getIt<Env>();

  Logger.root.level = Level.LEVELS.firstWhere(
    (e) => e.name == env.logLevel,
    orElse: () => kDebugMode ? Level.INFO : Level.ALL,
  );

  if (kDebugMode) {
    Logger.root.onRecord.listen(
      // ignore: avoid_print //
      (e) => print('${e.level.name}: ${e.message}'),
    );
  } else if (sentryDsn.isNotEmpty) {
    configureSentryLogBridge();
  }

  return getIt;
}
