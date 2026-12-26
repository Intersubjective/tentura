// The process environment cannot be changed from inside a test, so Env is
// built here, in a child process whose variables the test controls.
// Env is reached through Function.apply/dynamic so that a setting that does not
// exist fails the scenario that uses it, not the compilation of the whole file.
// ignore_for_file: avoid_dynamic_calls, avoid_catching_errors

import 'dart:convert';
import 'dart:io';

import 'package:tentura_server/env.dart';

/// Arguments: the environment name and a JSON map of constructor arguments.
void main(List<String> arguments) {
  final overrides = jsonDecode(arguments[1]) as Map<String, dynamic>;
  Map<String, Object?> result;
  try {
    final dynamic env = Function.apply(Env.new, const [], {
      #environment: arguments[0],
      #printEnv: false,
      for (final MapEntry(:key, :value) in overrides.entries)
        Symbol(key): value,
    });
    result = {
      'id': env.telegramLoginClientId as String,
      'secret': env.telegramLoginClientSecret as String,
    };
  } on StateError catch (e) {
    result = {'error': e.message};
  }
  stdout.writeln(jsonEncode(result));
}
