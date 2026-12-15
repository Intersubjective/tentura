import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/components/room_message_bubble_shape.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';

Finder messageTile(String id) => find.byWidgetPredicate(
  (widget) => widget is RoomMessageTile && widget.message.id == id,
  description: 'message tile for $id',
);

Finder messageBubble(String id) => find.descendant(
  of: messageTile(id),
  matching: find.byWidgetPredicate(
    (widget) => widget is Material && widget.shape is RoomMessageBubbleShape,
    description: 'painted message bubble',
  ),
);
