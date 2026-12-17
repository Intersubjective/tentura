import 'dart:io';

/// Use the SDK of the running Flutter tool, not a `flutter` shim on PATH.
/// Under standalone Dart the analyzer can infer its SDK from the executable.
String? get analyzerSdkPath {
  final root = Platform.environment['FLUTTER_ROOT'];
  return root == null ? null : '$root/bin/cache/dart-sdk';
}
