import 'dart:convert';

import 'package:flutter/material.dart';

MemoryImage testPhotoProvider() => MemoryImage(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAD0lEQVQImWNgYGAEgAAAABUAABB0xgAAAABJRU5ErkJggg==',
  ),
);
