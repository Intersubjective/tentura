import 'package:characters/characters.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/exception.dart';

/// Length rules for user text after trimming.
abstract final class TextLengthPolicy {
  static bool exceeds(String trimmed, int limit) =>
      trimmed.length > limit && trimmed.characters.skip(limit).isNotEmpty;

  static void assertRoomBodyWithinLimit(String trimmed) {
    if (exceeds(trimmed, kMaxRoomMessageBodyLength)) {
      throw const BeaconCreateException(description: 'Message is too long');
    }
  }
}
