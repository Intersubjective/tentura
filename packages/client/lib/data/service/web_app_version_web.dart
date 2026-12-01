import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

import 'web_app_version_parser.dart';

/// Reads the semver stamped into this page's bootstrap URL at build time.
/// The Flutter development server supplies `/version.json` instead.
///
/// Avoids `package_info_plus` on web, which corrupts `/app-assets/` URLs when
/// resolving `AssetManager.baseUrl`.
Future<String> getWebAppVersion() async {
  final bootstrap = web.document.querySelector(
    'script[src^="flutter_bootstrap.js?v="]',
  );
  final src = bootstrap?.getAttribute('src');
  if (src != null) {
    final version = Uri.tryParse(src)?.queryParameters['v']?.split('-').first;
    if (version != null && version != '0.0.0') return version;
  }
  try {
    final cacheBuster = DateTime.now().millisecondsSinceEpoch;
    final url = Uri.parse(
      '${web.window.location.origin}/version.json?cachebuster=$cacheBuster',
    );
    final response = await http.get(url);
    if (response.statusCode != 200) return '';
    return parseWebAppVersionFromJson(response.body) ?? '';
  } on Object {
    return '';
  }
}
