// Shared fixtures for the single-pane (phone) Request layout tests.

import 'package:flutter/widgets.dart';

import 'package:tentura/domain/entity/image_entity.dart';

import 'beacon_view_screen_harness.dart';

/// The reference RU phone the mobile Request review was reported on.
const kRequestRuPhone = Size(362, 659);

/// A Request title far longer than one toolbar line, in RU.
const kRequestLongRuTitle =
    'Помогите перевезти книжные стеллажи из старой библиотеки '
    'в новый общественный центр на соседней улице до выходных';

/// A Request photo, so Overview has a gallery to scroll.
const kRequestPhoto = ImageEntity(
  id: 'Irequestphoto1',
  authorId: kBeaconViewHarnessAuthorId,
  width: 800,
  height: 600,
);
