import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_actions_sheet.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_copy_destination_sheet.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_history_sheet.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/ui/beacon/beacon_room_navigation_scope.dart';

/// Opens manage/edit/remove actions using the live [BeaconViewCubit].
///
/// [pageContext] must belong to the page that owns the cubit (not the facts
/// sheet builder), so confirm/edit still work if that sheet is dismissed.
Future<void> showBeaconFactActions(
  BuildContext pageContext, {
  required BeaconViewCubit cubit,
  required BeaconFactCard fact,
  bool allowMutation = true,
  void Function(BeaconFactCard fact)? onUseElsewhere,
  BeaconFactOrigin? copyArrival,
}) {
  final navigation = BeaconRoomNavigationScope.maybeOf(pageContext);
  bool canMutate() =>
      allowMutation && cubit.state.beacon.status.allowsDiscussionWrites;
  return showFactActionsHostSheet(
    pageContext,
    fact: fact,
    onUseElsewhere:
        onUseElsewhere ??
        (f) => unawaited(showFactCopyDestinationSheet(pageContext, fact: f)),
    copyArrival: copyArrival,
    onSave: factSaveAction(fact, refreshFacts: cubit.refreshFactCards),
    canMutate: canMutate(),
    onCorrect: ({required factCardId, required newText, attachmentsJson}) =>
        cubit.correctFact(
          factCardId: factCardId,
          newText: newText,
          attachmentsJson: attachmentsJson,
        ),
    onRemove: ({required factCardId}) =>
        cubit.removeFact(factCardId: factCardId),
    onSetVisibility: ({required factCardId, required visibility}) =>
        cubit.setFactVisibility(
          factCardId: factCardId,
          visibility: visibility,
        ),
    // Opens General at the fact's message (#373). The Facts sheet is closed
    // first so the chat is in view.
    onJumpToSource: navigation == null
        ? null
        : (messageId) {
            Navigator.of(pageContext).popUntil((route) => route is! PopupRoute);
            unawaited(navigation.openGeneralAnchor(messageId: messageId));
          },
    onEditHistory: (f) => unawaited(
      showFactHistorySheet(
        pageContext,
        beaconId: cubit.state.beacon.id,
        factCardId: f.id,
        baseRevisionSeq: f.revisionSeq,
        canMutate: canMutate(),
        originBeaconKind: f.originBeaconKind,
      ),
    ),
  );
}
