/// A nonempty list of validated OAuth callbacks in their registered spelling.
final class AgentRedirectUris {
  const AgentRedirectUris._(this.values, this._keys);

  final List<String> values;
  final Set<String> _keys;

  bool matches(String value) => _keys.contains(_comparisonKey(value));

  static AgentRedirectUris? tryParse(Object? input) {
    if (input is! List<Object?> || input.isEmpty) return null;
    final values = <String>[];
    final keys = <String>{};
    for (final value in input) {
      if (value is! String) return null;
      final key = _comparisonKey(value);
      if (key == null) return null;
      values.add(value);
      keys.add(key);
    }
    return AgentRedirectUris._(
      List.unmodifiable(values),
      Set.unmodifiable(keys),
    );
  }

  static final _invalidCharacters = RegExp(r'[\s\x00-\x1f\x7f\\*]');
  static final _loopbackAuthority = RegExp(
    r'^(http://(?:127\.0\.0\.1|\[::1\]|localhost))(?::[0-9]+)?(?=[/?]|$)',
    caseSensitive: false,
  );

  static String? _comparisonKey(String value) {
    if (_invalidCharacters.hasMatch(value)) return null;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.host.contains('%') ||
        uri.authority.contains('@') ||
        uri.hasFragment) {
      return null;
    }
    if (uri.scheme == 'https') return value;
    final loopback = _loopbackAuthority.firstMatch(value);
    final authority = loopback?.group(1);
    if (loopback == null || authority == null) return null;
    return authority + value.substring(loopback.end);
  }
}
