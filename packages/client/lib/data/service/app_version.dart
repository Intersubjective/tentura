import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'web_app_version.dart';

Future<String> readAppVersion() async =>
    kIsWeb ? getWebAppVersion() : (await PackageInfo.fromPlatform()).version;
