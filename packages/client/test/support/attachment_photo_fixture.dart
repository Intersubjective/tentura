import 'dart:convert';

import 'package:flutter/painting.dart';

/// A decodable PNG for attachment previews that exercise the image codec.
MemoryImage testAttachmentPhoto() => MemoryImage(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNwaDjwHwAFBAKAPJ4DgAAAAABJRU5ErkJggg==',
  ),
);
