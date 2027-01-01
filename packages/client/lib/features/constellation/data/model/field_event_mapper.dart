import 'package:tentura/data/model/image_model_v2.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';

import '../gql/_g/field_event.data.gql.dart';

ConstellationFieldEvent<ImageEntity> mapFieldEvent(GFieldEvent event) =>
    ConstellationFieldEvent(
      key: event.key,
      type: ConstellationFieldEventType.values.byName(event.type),
      beaconId: event.beaconId,
      title: event.title,
      occurredAt: DateTime.parse(event.occurredAt).toUtc(),
      authorId: event.authorId,
      authorName: event.authorName,
      authorImage: switch (event.authorImage) {
        final image? => ImageModelV2(image).asEntity,
        null => null,
      },
    );
