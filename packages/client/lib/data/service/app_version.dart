import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// The version of the running build. Flutter defines FLUTTER_BUILD_NAME from
/// the web build name, which defaults to the version in pubspec.yaml.
Future<String> readAppVersion() async => kIsWeb
    ? const String.fromEnvironment('FLUTTER_BUILD_NAME')
    : (await PackageInfo.fromPlatform()).version;
