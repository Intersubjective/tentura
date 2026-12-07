import 'dart:io';

import 'package:shelf_plus/shelf_plus.dart';

import '../../utils/ip_network.dart';

abstract final class ClientIpResolver {
  static String resolve(Request request, List<IpNetwork> trustedProxyCidrs) {
    final info = request.context['shelf.io.connection_info'];
    if (info is! HttpConnectionInfo) return 'unknown';
    final peer = canonicalIp(info.remoteAddress);
    bool trusted(InternetAddress address) =>
        trustedProxyCidrs.any((network) => network.contains(address));

    final chain = request.headers['x-forwarded-for'];
    if (chain != null && trusted(peer)) {
      for (final hop in chain.split(',').reversed) {
        final parsed = InternetAddress.tryParse(hop.trim());
        // A malformed hop breaks the trusted chain.
        if (parsed == null) break;
        final address = canonicalIp(parsed);
        if (!trusted(address)) return address.address;
      }
    }
    return peer.address;
  }
}
