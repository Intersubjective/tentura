import 'package:tentura/data/gql/_g/schema.schema.gql.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

Gv2_ConstellationAnchorPositionInput anchorPositionToWire(
  ConstellationAnchorPosition position,
) => Gv2_ConstellationAnchorPositionInput(
  (builder) => builder
    ..xUnits = position.xUnits
    ..yUnits = position.yUnits
    ..coordinateSpaceVersion = position.coordinateSpaceVersion,
);
