import 'dart:convert';

import 'package:tentura_server/env.dart';

void main(List<String> args) {
  final env = Env(
    environment: args.single,
    serverUri: Uri.parse('http://127.0.0.1:2080'),
    printEnv: false,
  );
  print(
    jsonEncode({'microseconds': env.authRevocationCacheTtl.inMicroseconds}),
  );
}
