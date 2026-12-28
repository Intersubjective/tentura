import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_root/domain/entity/coordinates.dart';

import 'package:tentura_server/domain/entity/beacon_entity.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';

import '../database/tentura_db.dart';
import 'image_mapper.dart';
import 'user_mapper.dart';

BeaconEntity beaconModelToEntity(
  Beacon model, {
  required User author,
  List<Image>? images,
}) => BeaconEntity(
  id: model.id,
  title: model.title,
  context: model.context,
  status: BeaconStatus.fromSmallint(model.status),
  statusChangedAt: model.statusChangedAt?.dateTime,
  description: model.description,
  author: userModelToEntity(author),
  createdAt: model.createdAt.dateTime,
  updatedAt: model.updatedAt.dateTime,
  startAt: model.startAt?.dateTime,
  endAt: model.endAt?.dateTime,
  deadlineDate: switch (model.deadlineDate) {
    final date? => DateTime.utc(date.year, date.month, date.day),
    null => null,
  },
  expiresAt: model.expiresAt?.dateTime,
  coordinates: model.lat != null && model.long != null
      ? Coordinates(lat: model.lat!, long: model.long!)
      : null,
  addressLabel: model.addressLabel,
  images: images?.map(imageModelToEntity).toList() ?? const [],
  tags: model.tags.split(',').toSet(),
  needs: model.needs.isEmpty
      ? const <String>{}
      : model.needs.split(',').toSet(),
  primaryNeedSlug: model.primaryNeedSlug,
  heroIconId: model.heroIconId,
  heroColorId: model.heroColorId,
  coverImageId: model.coverImageId?.uuid,
  coverSource: BeaconCoverSource.fromWireOrPhoto(model.coverSource),
  coverThumbImageId: model.coverThumbImageId?.uuid,
  lineageParentBeaconId: model.lineageParentBeaconId,
  lineageRootBeaconId: model.lineageRootBeaconId,
  parentBeaconId: model.parentBeaconId,
  publishedAt: model.publishedAt?.dateTime,
  isDiscoverable: model.isDiscoverable,
  kind: BeaconKind.fromValue(model.kind),
  forwardPolicy: BeaconForwardPolicyValue.fromValue(model.forwardPolicy),
  lastActivityAt: model.lastActivityAt?.dateTime,
  postRootMessageId: model.postRootMessageId,
);
