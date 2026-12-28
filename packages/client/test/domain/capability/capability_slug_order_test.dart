import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_cover_source.dart';

void main() {
  group('BeaconCoverSource wire contract', () {
    test('parse accepts explicit wire values', () {
      expect(BeaconCoverSource.parse(0), BeaconCoverSource.photo);
      expect(BeaconCoverSource.parse(1), BeaconCoverSource.symbol);
      expect(BeaconCoverSource.photo.wireValue, 0);
      expect(BeaconCoverSource.symbol.wireValue, 1);
    });

    test('parse rejects unknown values', () {
      expect(() => BeaconCoverSource.parse(2), throwsArgumentError);
      expect(() => BeaconCoverSource.parse(-1), throwsArgumentError);
    });

    test('fromWireOrPhoto tolerates null and unknown', () {
      expect(BeaconCoverSource.fromWireOrPhoto(null), BeaconCoverSource.photo);
      expect(BeaconCoverSource.fromWireOrPhoto(0), BeaconCoverSource.photo);
      expect(BeaconCoverSource.fromWireOrPhoto(1), BeaconCoverSource.symbol);
      expect(BeaconCoverSource.fromWireOrPhoto(99), BeaconCoverSource.photo);
    });
  });
}
