List<Uri> mapsScriptUrls() =>
    throw UnsupportedError('Maps script DOM is web-only');

// The vendor bootstrap loads its own modules. Count only app entry scripts.
Iterable<Uri> mapsBootstrapUrls() =>
    mapsScriptUrls().where((url) => url.path == '/maps/api/js');
