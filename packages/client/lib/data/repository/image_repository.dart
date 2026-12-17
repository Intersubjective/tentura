import 'dart:math' as math;
import 'dart:typed_data';

import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:image_cropper/image_cropper.dart';
import 'package:injectable/injectable.dart';
import 'package:image_picker/image_picker.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/domain/exception/private_photo_pick_exception.dart';
import 'package:tentura/domain/port/beacon_image_port.dart';
import 'package:tentura_root/utils/jpeg_frame_size.dart';

import 'avatar_crop_mask.dart';
import 'read_blob_url_stub.dart'
    if (dart.library.js_interop) 'read_blob_url_web.dart';
import 'write_crop_source_stub.dart'
    if (dart.library.js_interop) 'write_crop_source_web.dart'
    if (dart.library.io) 'write_crop_source_io.dart';

/// Output name for cropped avatar bytes (always JPEG from ImageCropper).
const _kCroppedAvatarFileName = 'avatar_crop.jpg';

@Singleton(env: [Environment.dev, Environment.prod])
class ImageRepository implements BeaconImagePort {
  final _imagePicker = ImagePicker();

  /// Picks and prepares a private photo for preview and upload.
  Future<ImagePicked?> pickImage() async {
    final xFile = await _imagePicker.pickImage(source: ImageSource.gallery);
    if (xFile == null) return null;
    if (await xFile.length() > kMaxImageUploadBytes) {
      throw PrivatePhotoPickException.tooLarge;
    }
    final bytes = await xFile.readAsBytes();
    if (bytes.length > kMaxImageUploadBytes) {
      throw PrivatePhotoPickException.tooLarge;
    }

    return ImagePicked(
      bytes: _preparePrivatePhoto(bytes),
      fileName: xFile.name,
    );
  }

  /// Gallery pick, then native/web crop UI (1:1).
  ///
  /// Picker does not downscale first: the cropper must see full pixels so the
  /// exported region matches the user's crop. Output is capped via
  /// [ImageCropper] `maxWidth` / `maxHeight`.
  ///
  /// Set [circularWebMask] for profile avatar crop on web (circular preview).
  Future<ImagePicked?> pickAndCropImage(
    List<PlatformUiSettings> cropUiSettings, {
    bool circularWebMask = false,
  }) async {
    final xFile = await _imagePicker.pickImage(
      source: ImageSource.gallery,
    );
    if (xFile == null) return null;

    return _cropSourcePath(
      xFile.path,
      cropUiSettings,
      circularWebMask: circularWebMask,
    );
  }

  /// Open the crop UI for existing image bytes (e.g. current profile photo).
  Future<ImagePicked?> cropImageBytes(
    Uint8List bytes,
    List<PlatformUiSettings> cropUiSettings, {
    bool circularWebMask = false,
  }) async {
    final sourcePath = await writeCropSourceBytes(bytes);
    try {
      return await _cropSourcePath(
        sourcePath,
        cropUiSettings,
        circularWebMask: circularWebMask,
      );
    } finally {
      await disposeCropSourcePath(sourcePath);
    }
  }

  @override
  Future<Uint8List> fetchImageBytes(String url) async {
    final uploadedUri = uploadedImageDownloadUri(url);
    if (uploadedUri != null) {
      return GetIt.I<RemoteApiService>().fetchAuthenticatedBytes(uploadedUri);
    }
    final response = await http.get(Uri.parse(url));
    if (response.statusCode != 200) {
      throw FormatException('Failed to load image (${response.statusCode})');
    }
    return response.bodyBytes;
  }

  Future<ImagePicked?> _cropSourcePath(
    String sourcePath,
    List<PlatformUiSettings> cropUiSettings, {
    bool circularWebMask = false,
  }) async {
    setAvatarCropMaskEnabled(circularWebMask);
    try {
      final croppedFile = await ImageCropper().cropImage(
        sourcePath: sourcePath,
        aspectRatio: const CropAspectRatio(ratioX: 1, ratioY: 1),
        maxWidth: kImageMaxDimension,
        maxHeight: kImageMaxDimension,
        uiSettings: cropUiSettings,
      );
      if (croppedFile == null) return null;

      return await _croppedFileToPicked(croppedFile);
    } finally {
      setAvatarCropMaskEnabled(false);
    }
  }

  /// Attachment validation needs the original bytes, before any conversion.
  @override
  Future<List<ImagePicked>> pickMultipleImages() => _pickGalleryImages();

  Future<List<ImagePicked>> _pickGalleryImages({double? maxDimension}) async {
    final files = await _imagePicker.pickMultiImage(
      maxHeight: maxDimension,
      maxWidth: maxDimension,
    );
    return [
      for (final file in files)
        ImagePicked(bytes: await file.readAsBytes(), fileName: file.name),
    ];
  }

  Future<ImagePicked> _croppedFileToPicked(CroppedFile croppedFile) async {
    final path = croppedFile.path;
    final Uint8List raw;
    // Web: CroppedFile uses http.readBytes(blob:) which can return wrong data;
    // read the canvas blob with fetch instead (read_blob_url_web.dart).
    if (path.startsWith('blob:')) {
      raw = await readBlobUrlBytes(path);
    } else {
      raw = await croppedFile.readAsBytes();
    }
    return ImagePicked(bytes: raw, fileName: _kCroppedAvatarFileName);
  }
}

/// The Request editor still uses size-limited, JPEG-normalized gallery photos.
final class BeaconImageRepository implements BeaconImagePort {
  const BeaconImageRepository(this._images);

  final ImageRepository _images;

  @override
  Future<List<ImagePicked>> pickMultipleImages() async {
    final images = await _images._pickGalleryImages(
      maxDimension: kImageMaxDimension.toDouble(),
    );
    return [
      for (final image in images)
        if (_normalize(image) case final normalized?) normalized,
    ];
  }

  @override
  Future<Uint8List> fetchImageBytes(String url) => _images.fetchImageBytes(url);

  static ImagePicked? _normalize(ImagePicked image) {
    final ImagePicked(bytes: rawBytes, :fileName) = image;
    final name = fileName.toLowerCase();
    if (name.endsWith('.jpg') || name.endsWith('.jpeg')) return image;
    final decoded = switch (name) {
      _ when name.endsWith('.png') => img.decodePng(rawBytes),
      _ when name.endsWith('.webp') => img.decodeWebP(rawBytes),
      _ => img.decodeImage(rawBytes),
    };
    if (decoded == null) return null;
    return image.copyWith(bytes: img.encodeJpg(decoded));
  }
}

Uint8List _preparePrivatePhoto(Uint8List bytes) {
  final img.Decoder? decoder;
  final img.Image? decoded;
  try {
    decoder = img.findDecoderForData(bytes);
    if (decoder is img.PngDecoder) {
      // Read the PNG header before inflating its pixel data.
      final info = decoder.startDecode(bytes);
      if (info == null || info.width <= 0 || info.height <= 0) {
        throw PrivatePhotoPickException.invalidFormat;
      }
      if (info.width > kMaxPrivateAvatarPixels ~/ info.height) {
        throw PrivatePhotoPickException.tooLarge;
      }
      decoded = decoder.decodeFrame(0);
    } else {
      if (decoder is img.JpegDecoder) {
        final size = readJpegFrameSize(bytes);
        if (size == null) throw PrivatePhotoPickException.invalidFormat;
        if (size.width > kMaxPrivateAvatarPixels ~/ size.height) {
          throw PrivatePhotoPickException.tooLarge;
        }
      }
      decoded = decoder?.decode(bytes, frame: 0);
    }
  } catch (error) {
    // The decoder can report malformed bytes as a range error on a short scan.
    if (error case img.ImageException() || FormatException() || RangeError()) {
      throw PrivatePhotoPickException.invalidFormat;
    }
    rethrow;
  }
  if (decoded == null) throw PrivatePhotoPickException.invalidFormat;

  final pixels = decoded.width * decoded.height;
  if (pixels <= kMaxPrivateAvatarPixels) {
    return decoder is img.JpegDecoder ? bytes : img.encodeJpg(decoded);
  }

  final scale = math.sqrt(kMaxPrivateAvatarPixels / pixels);
  return img.encodeJpg(
    img.copyResize(
      decoded,
      width: math.max(1, (decoded.width * scale).floor()),
      height: math.max(1, (decoded.height * scale).floor()),
      interpolation: img.Interpolation.average,
    ),
  );
}
