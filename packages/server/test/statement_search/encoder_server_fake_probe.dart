/// `encoder_server_probe.dart` with a Dart encoder instead of the native one.
///
/// `App.run` hands [_load] to the encoder isolate, which calls it once there.
library;

import 'dart:io';

import 'package:tentura_server/app/app.dart';
import 'package:tentura_server/data/service/query_encoder_adapters.dart';
import 'package:tentura_server/domain/port/query_encoder_port.dart';
import 'package:tentura_server/env.dart';

import 'encoder_server_probe.dart';

void _record(String event) => File(
  '$probeDirectory/events',
).writeAsStringSync('$event\n', mode: FileMode.append, flush: true);

bool _switchedOn(String name) => File('$probeDirectory/$name').existsSync();

Future<void> _whileSwitchedOn(String name) async {
  while (_switchedOn(name)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

Future<QueryEncoderPort> _load(Env env) async {
  _record('open');
  await _whileSwitchedOn('hold-open');
  if (_switchedOn('fail-open')) throw StateError('No encoder here');
  return const QueryEncoderPort(_encode);
}

Future<QueryEncoding> _encode(String query) async {
  _record('received');
  await _whileSwitchedOn('hold-encode');
  if (query.startsWith('refuse')) throw StateError('Cannot encode $query');
  // Concurrent queries finish in another order than they arrived.
  await Future<void>.delayed(Duration(milliseconds: query.hashCode % 7));
  return const DeterministicQueryEncoder().encode(query);
}

Future<void> main() =>
    runServerProbe((env) => App().run(env, loadQueryEncoder: _load));
