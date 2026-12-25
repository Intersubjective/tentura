import 'dart:io';

import 'package:tentura_server/app/app.dart';
import 'package:tentura_server/app/sentry/sentry_init.dart';
import 'package:tentura_server/env.dart';

import 'utils/issue_jwt.dart';
import 'utils/convert_images.dart';
import 'utils/semantic_recovery.dart';

Future<void> main(List<String> args) async {
  switch (args.firstOrNull) {
    case null:
      final env = Env(
        environment: resolveServerEnvironment(
          Platform.environment['ENVIRONMENT'],
        ),
      );
      await initSentry(
        env: env,
        appRunner: () => App().run(env),
      );

    case 'jwt':
      issueJwt(args);

    case 'convert_images':
      await convertImages();

    case 'semantic_recovery':
      exit(await recoverSemanticSearch(args.sublist(1)));
  }
  exit(0);
}
