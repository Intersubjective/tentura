import 'dart:io';
import 'dart:typed_data';

/// The canonical form also groups IPv4-mapped socket addresses with IPv4.
InternetAddress canonicalIp(InternetAddress address) {
  final bytes = address.rawAddress;
  if (bytes.length == 16 &&
      bytes.take(10).every((byte) => byte == 0) &&
      bytes[10] == 255 &&
      bytes[11] == 255) {
    return InternetAddress.fromRawAddress(Uint8List.sublistView(bytes, 12));
  }
  return InternetAddress.fromRawAddress(bytes);
}

final class IpNetwork {
  IpNetwork._(InternetAddress address, this._prefix)
    : _bytes = address.rawAddress;

  final Uint8List _bytes;
  final int _prefix;

  static List<IpNetwork> parseList(String value) => List.unmodifiable(
    value.trim().isEmpty
        ? const <IpNetwork>[]
        : value.split(',').map((part) => IpNetwork.parse(part.trim())),
  );

  factory IpNetwork.parse(String value) {
    final parts = value.split('/');
    final address = InternetAddress.tryParse(parts.first);
    final prefix = parts.length == 2 ? int.tryParse(parts.last) : null;
    if (address == null ||
        prefix == null ||
        prefix < 0 ||
        prefix > address.rawAddress.length * 8) {
      throw FormatException('Invalid TRUSTED_PROXY_CIDRS entry', value);
    }
    final canonical = canonicalIp(address);
    final mapped = canonical.type != address.type;
    // A mapped prefix shorter than /96 is still an IPv6 network.
    return mapped && prefix >= 96
        ? IpNetwork._(canonical, prefix - 96)
        : IpNetwork._(address, prefix);
  }

  bool contains(InternetAddress address) {
    final bytes = address.rawAddress;
    if (bytes.length != _bytes.length) return false;
    final wholeBytes = _prefix ~/ 8;
    for (var index = 0; index < wholeBytes; index++) {
      if (bytes[index] != _bytes[index]) return false;
    }
    final remaining = _prefix % 8;
    if (remaining == 0) return true;
    final shift = 8 - remaining;
    return bytes[wholeBytes] >> shift == _bytes[wholeBytes] >> shift;
  }
}
