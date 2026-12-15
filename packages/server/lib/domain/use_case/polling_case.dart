import 'package:injectable/injectable.dart';
import 'package:tentura_server/domain/port/beacon_hierarchy_repository_port.dart';
import 'package:tentura_server/domain/use_case/room_write_guard.dart';
import 'package:tentura_server/domain/port/beacon_room_repository_port.dart';
import 'package:tentura_server/domain/port/discussion_product_policy_port.dart';
import 'package:tentura_server/domain/port/polling_act_repository_port.dart';
import 'package:tentura_server/domain/port/polling_repository_port.dart';
import 'package:tentura_server/domain/exception.dart';

import '_use_case_base.dart';

final class PollVoteRejected implements Exception {
  const PollVoteRejected(this.message);

  final String message;
}

@Singleton(order: 2)
final class PollingCase extends UseCaseBase {
  PollingCase(
    this._pollingActRepository,
    this._pollingRepository,
    this._roomRepository,
    this._hierarchyRepository,
    this._discussionPolicy, {
    required super.env,
    required super.logger,
  });

  final PollingActRepositoryPort _pollingActRepository;
  final PollingRepositoryPort _pollingRepository;
  final BeaconRoomRepositoryPort _roomRepository;
  final BeaconHierarchyRepositoryPort _hierarchyRepository;
  final DiscussionProductPolicyPort _discussionPolicy;

  Future<bool> create({
    required String authorId,
    required String pollingId,
    required List<String> variantIds,
    int? score,
  }) async {
    try {
      return await vote(
        authorId: authorId,
        pollingId: pollingId,
        variantIds: variantIds,
        score: score,
      );
    } on PollVoteRejected catch (error) {
      // Preserve the GraphQL mutation's argument errors.
      throw ArgumentError(error.message);
    }
  }

  /// Vote using the same rules as the app, optionally bound to a discussion.
  Future<bool> vote({
    required String authorId,
    required String pollingId,
    required List<String> variantIds,
    int? score,
    String? discussionId,
  }) async {
    try {
      final polling = await _pollingRepository.findById(pollingId);
      if (polling == null) throw PollVoteRejected('Poll not found: $pollingId');

      await _guardRoomBackedPollMutation(pollingId, discussionId);

      final pollType = polling.pollType;

      if (score != null) {
        if (pollType != 'range') {
          throw const PollVoteRejected('score only valid for range polls');
        }
        if (score < 0 || score > 5) {
          throw const PollVoteRejected('score must be 0–5');
        }
      }
      if (pollType == 'single' && variantIds.length != 1) {
        throw const PollVoteRejected(
          'single polls accept exactly one variantId',
        );
      }

      await _pollingActRepository.upsert(
        authorId: authorId,
        pollingId: pollingId,
        variantIds: variantIds,
        pollType: pollType,
        allowRevote: polling.allowRevote,
        score: score,
      );
      return true;
    } catch (error) {
      if (_hierarchyRepository.isReadOnlyRoomWriteError(error)) {
        throw kRoomReadOnlyException;
      }
      rethrow;
    }
  }

  // DORMANT(item-threads): rejects poll mutations on item-thread-scoped room messages.
  // Rooms are General-only (guard: beacon_room_message_general_only_guard, DiscussionScopeDisabledException); thread_item_id is always NULL for new rows. Do not design for this path. See #192.
  Future<void> _guardRoomBackedPollMutation(
    String pollingId,
    String? discussionId,
  ) async {
    final message = await _roomRepository.getRoomMessageByLinkedPollingId(
      pollingId,
    );
    if (discussionId != null && message?.beaconId != discussionId) {
      throw const UnauthorizedException(description: 'Wrong discussion');
    }
    if (message == null) return;
    if (!_discussionPolicy.isDiscussionScopeEnabled(
      threadScopeId: message.threadItemId,
    )) {
      throw const DiscussionScopeDisabledException();
    }
    await _hierarchyRepository.rejectIfRoomReadOnly(message.beaconId);
  }
}
