import 'package:web/web.dart' as web;

List<Uri> mapsScriptUrls() {
  final scripts = web.document.querySelectorAll(
    'script[src*="maps.googleapis.com"]',
  );
  return [
    for (var index = 0; index < scripts.length; index++)
      Uri.parse((scripts.item(index)! as web.HTMLScriptElement).src),
  ];
}

// The vendor bootstrap loads its own modules. Count only app entry scripts.
Iterable<Uri> mapsBootstrapUrls() =>
    mapsScriptUrls().where((url) => url.path == '/maps/api/js');
