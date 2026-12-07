import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

/// Authenticates cached responses against the hash of the spent credential.
final class OAuthRefreshGrace {
  OAuthRefreshGrace(List<int> secret)
    : _key = KeyParameter(
        Uint8List.fromList(
          Hmac(
            sha256,
            secret,
          ).convert(utf8.encode('oauth-refresh-grace-v1')).bytes,
        ),
      );

  static const _nonceLength = 12;
  static const _tagBits = 128;

  final KeyParameter _key;

  Uint8List seal(String hash, String value) {
    final random = Random.secure();
    final nonce = Uint8List.fromList(
      List.generate(_nonceLength, (_) => random.nextInt(256)),
    );
    final encrypted = _cipher(true, nonce, hash).process(utf8.encode(value));
    return Uint8List.fromList([...nonce, ...encrypted]);
  }

  String? open(String hash, Uint8List sealed) {
    if (sealed.length < _nonceLength + _tagBits ~/ 8) return null;
    final nonce = Uint8List.sublistView(sealed, 0, _nonceLength);
    final encrypted = Uint8List.sublistView(sealed, _nonceLength);
    try {
      return utf8.decode(_cipher(false, nonce, hash).process(encrypted));
    } on InvalidCipherTextException {
      return null;
    }
  }

  GCMBlockCipher _cipher(bool encrypt, Uint8List nonce, String hash) =>
      GCMBlockCipher(AESEngine())..init(
        encrypt,
        AEADParameters(_key, _tagBits, nonce, utf8.encode(hash)),
      );
}
