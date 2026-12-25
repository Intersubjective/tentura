import 'dart:typed_data';

/// Encodes for the index. Unlike a query, this waits as long as it takes.
abstract interface class IndexEncoderPort {
  Future<IndexEncoding> encodePassage(String text);

  /// A query, in the space where query vectors are compared with passages.
  Future<IndexEncoding> encodeBackground(String text);
}

sealed class IndexEncoding {
  const IndexEncoding();
}

final class IndexEncoded extends IndexEncoding {
  const IndexEncoded(this.vector);

  final Float32List vector;
}

/// The encoder tried this text and could not encode it.
final class IndexEncodingFailed extends IndexEncoding {
  const IndexEncodingFailed();
}

/// The encoder did not take the text: its queue is full or it is stopping.
final class IndexEncodingRefused extends IndexEncoding {
  const IndexEncodingRefused();
}
