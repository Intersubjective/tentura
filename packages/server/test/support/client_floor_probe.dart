import 'dart:io';

import 'package:tentura_server/env.dart';

void main() {
  if (Platform.environment.containsKey('MIN_CLIENT_VERSION')) {
    throw StateError(
      'The compiled floor probe requires no MIN_CLIENT_VERSION.',
    );
  }
  stdout.writeln(Env().minClientVersion);
}
