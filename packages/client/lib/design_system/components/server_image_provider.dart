import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/data/service/remote_api_client/exception.dart';
import 'package:tentura/data/service/remote_api_service.dart';

/// Loads app uploads with the current session's access token. Public assets
/// and external links use Flutter's ordinary, uncredentialed NetworkImage.
ImageProvider<Object> serverImageProvider(String url) {
  final uri = uploadedImageDownloadUri(url);
  if (uri == null) return NetworkImage(url);
  return UploadedImageProvider._(
    uri,
    GetIt.I.isRegistered<RemoteApiService>()
        ? GetIt.I<RemoteApiService>()
        : null,
  );
}

/// Uses Flutter's bounded decoded image cache, partitioned by auth generation.
@immutable
final class UploadedImageProvider extends ImageProvider<UploadedImageProvider> {
  UploadedImageProvider._(this.uri, this._remote)
    : _generation = _remote?.authGeneration;

  final Uri uri;
  final RemoteApiService? _remote;
  final int? _generation;

  @override
  Future<UploadedImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    UploadedImageProvider key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: key._decode(decode),
    scale: 1,
    debugLabel: key.uri.toString(),
  );

  Future<ui.Codec> _decode(ImageDecoderCallback decode) async {
    final remote = _remote;
    if (remote == null || remote.authGeneration != _generation) {
      throw const AuthenticationNoKeyException();
    }
    final bytes = await remote.fetchAuthenticatedBytes(uri);
    if (remote.authGeneration != _generation) {
      throw const AuthenticationNoKeyException();
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is UploadedImageProvider &&
      uri == other.uri &&
      identical(_remote, other._remote) &&
      _generation == other._generation;

  @override
  int get hashCode => Object.hash(uri, _remote, _generation);
}
