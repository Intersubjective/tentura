import 'dart:io';

Map<String, Object> shelfTestPeer(String address) => {
  'shelf.io.connection_info': _TestConnectionInfo(address),
};

final class _TestConnectionInfo implements HttpConnectionInfo {
  _TestConnectionInfo(String address)
    : remoteAddress = InternetAddress(address);

  @override
  final InternetAddress remoteAddress;

  @override
  int get remotePort => 49152;

  @override
  int get localPort => 443;
}
