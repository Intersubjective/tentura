import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

String newOAuthSecret() {
  final random = Random.secure();
  return _base64UrlUnpadded(List<int>.generate(32, (_) => random.nextInt(256)));
}

String hashOAuthSecret(String secret) =>
    sha256.convert(utf8.encode(secret)).toString();

String oauthPkceChallenge(String verifier) =>
    _base64UrlUnpadded(sha256.convert(utf8.encode(verifier)).bytes);

String _base64UrlUnpadded(List<int> bytes) =>
    base64UrlEncode(bytes).replaceAll('=', '');
