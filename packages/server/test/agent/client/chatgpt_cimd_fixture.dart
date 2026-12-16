import 'dart:convert';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/cimd_document_fetcher.dart';

const chatGptClientId = 'https://chatgpt.com/oauth/client.json';
const chatGptRedirect = 'https://chatgpt.com/connector_platform_oauth_redirect';
const chatGptMetadata = <String, Object?>{
  'client_id': chatGptClientId,
  'client_name': 'ChatGPT',
  'redirect_uris': [chatGptRedirect],
  'token_endpoint_auth_method': 'private_key_jwt',
  'token_endpoint_auth_methods_supported': ['none', 'private_key_jwt'],
  'jwks_uri': 'https://chatgpt.com/oauth/jwks.json',
  'grant_types': [
    'authorization_code',
    'refresh_token',
    'urn:ietf:params:oauth:grant-type:jwt-bearer',
  ],
};

const chatGptAuthorizeParams = {
  'client_id': chatGptClientId,
  'redirect_uri': chatGptRedirect,
};

Future<void> installChatGptCimdDocument() async {
  await getIt.unregister<CimdDocumentFetcher>();
  getIt.registerSingleton<CimdDocumentFetcher>(const _ChatGptDocumentFetcher());
}

final class _ChatGptDocumentFetcher implements CimdDocumentFetcher {
  const _ChatGptDocumentFetcher();

  @override
  Future<CimdDocument> fetch(Uri url, {required int byteCap}) async {
    if (url != Uri.parse(chatGptClientId)) {
      throw StateError('Unexpected CIMD fetch: $url');
    }
    return (
      bytes: utf8.encode(jsonEncode(chatGptMetadata)),
      url: url,
      cacheControl: const ['max-age=3600'],
      age: const <String>[],
    );
  }
}
