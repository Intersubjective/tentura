/// Unavailable inference is distinct from a successful search with no hits.
class QueryEncoderPort {
  const QueryEncoderPort(this.encode);

  final Future<QueryEncoding> Function(String query) encode;
}

sealed class QueryEncoding {
  const QueryEncoding();
}

final class QueryEncoded extends QueryEncoding {
  QueryEncoded(List<double> vector) : vector = List.unmodifiable(vector);

  /// Unit vector in the same space as the indexed passages.
  final List<double> vector;
}

final class QueryEncodingUnavailable extends QueryEncoding {
  const QueryEncodingUnavailable();
}
