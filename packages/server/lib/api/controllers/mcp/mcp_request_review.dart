part of 'mcp_request_writes.dart';

const mcpReviewAct = 'tentura_request_review_act';
const mcpReviewRevoke = 'tentura_request_review_revoke';
const _invalidReview = McpPrivateWriteRefusal({'code': 'invalid_request'});
const _rows = {
  'type': 'array',
  'items': {'type': 'object'},
};
const _boolean = {'type': 'boolean'};

extension _ReviewTools on McpRequestWrites {
  Map<String, McpPrincipalTool> get _reviewTools => {
    'tentura_request_review': _tool(
      'Read my Final check and personal result',
      const {'request_id': _string},
      const ['request_id'],
      _review,
      scope: 'tentura.read',
      readOnly: true,
      outward: false,
      resultFields: const {
        'result': {
          'type': ['object', 'null'],
        },
      },
      optionalResults: const {
        'epoch': {'type': 'integer'},
        'status': {'type': 'integer'},
        'role': {
          'enum': ['author', 'voter', 'member'],
        },
        'closesAt': _string,
        'earlyCloseAt': {
          'type': ['string', 'null'],
        },
        'extensionsUsed': {'type': 'integer'},
        'members': _rows,
        'myMarks': _ids,
        'outcomes': _rows,
        'split': _rows,
        'story': {'type': 'object'},
        'canCloseNow': _boolean,
        'canReopen': _boolean,
        'mySupport': _ids,
        'inCalcText': _string,
      },
    ),
    mcpReviewAct: _tool(
      'Apply an explicit Final check decision at the current epoch',
      const {
        ..._outward,
        'expected_epoch': {'type': 'integer', 'minimum': 1},
        'action': {
          'enum': [
            'outcome',
            'story',
            'split',
            'acknowledge',
            'mark',
            'support',
            'done',
            'skip',
          ],
        },
        'user_id': _string,
        'outcome': {
          'enum': ['done', 'notDone', 'cantJudge', 'clear'],
        },
        'body': _string,
        'split': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {
              'user_id': _string,
              'pct': {'type': 'integer'},
            },
            'required': ['user_id', 'pct'],
            'additionalProperties': false,
          },
        },
        'on': _boolean,
        'tags': {
          'type': 'array',
          'items': {'enum': kCapabilitySlugOrder},
        },
        'attribution': {
          'enum': ['named', 'anonymous'],
        },
      },
      const ['operation_id', 'request_id', 'expected_epoch', 'action'],
      _reviewAct,
      optionalResults: const {
        'released': {
          'type': ['string', 'null'],
        },
      },
    ),
    mcpReviewRevoke: _tool(
      'Withdraw my finalized acknowledgement of one contribution tag',
      const {
        ..._outward,
        'user_id': _string,
        'tag': {'enum': kCapabilitySlugOrder},
      },
      const ['operation_id', 'request_id', 'user_id', 'tag'],
      _revoke,
      destructive: true,
      outward: false,
    ),
  };

  Future<_Json> _review(AuthenticatedAgent agent, _Json args) async {
    final id = args['request_id'];
    if (id is! String || args.length != 1) throw _invalidReview;
    final viewer = agent.principal.userId;
    final ClosureStateView state;
    try {
      state = await _closure.state(beaconId: id, viewerId: viewer);
    } on IdNotFoundException {
      // A blocked member retains only the app's personal finalized result.
      final result = await _closure.resultForViewer(
        beaconId: id,
        viewerId: viewer,
      );
      if (result == null) throw _unavailable;
      return {'request_id': id, 'result': closureResultFields(result)};
    }
    if (state.epoch == 0) throw _unavailable;
    final result =
        state.role != ClosureRole.author &&
            state.status == ClosureEpochStatus.finalized
        ? await _closure.resultForViewer(beaconId: id, viewerId: viewer)
        : null;
    return {
      'request_id': id,
      ...closureStateFields(state),
      'result': closureResultFields(result),
    };
  }

  Future<_Json> _reviewAct(AuthenticatedAgent agent, _Json args) async {
    final id = args['request_id'];
    final epoch = args['expected_epoch'];
    if (id is! String || epoch is! int) throw _invalidReview;
    final actor = agent.principal.userId;
    try {
      switch (args) {
        case {
              'action': 'outcome',
              'user_id': final String helper,
              'outcome': final String choice,
            }
            when args.length == 5:
          await _closure.saveOutcome(
            authorId: actor,
            beaconId: id,
            expectedEpoch: epoch,
            helperId: helper,
            outcome: choice == 'clear'
                ? null
                : ClosureOutcome.values.asNameMap()[choice] ??
                      (throw _invalidReview),
          );
        case {'action': 'story', 'body': final String body}
            when args.length == 4:
          await _closure.saveStory(
            authorId: actor,
            beaconId: id,
            expectedEpoch: epoch,
            body: body,
          );
        case {'action': 'split', 'split': final List<Object?> rows}
            when args.length == 4:
          final split = <String, int>{};
          for (final row in rows) {
            if (row case {
              'user_id': final String user,
              'pct': final int pct,
            } when row.length == 2 && !split.containsKey(user)) {
              split[user] = pct;
            } else {
              throw _invalidReview;
            }
          }
          await _closure.saveAuthorSplit(
            authorId: actor,
            beaconId: id,
            expectedEpoch: epoch,
            split: split.isEmpty ? null : split,
          );
        case {
              'action': 'acknowledge',
              'user_id': final String helper,
              'tags': final List<Object?> tags,
            }
            when args.length == (args.containsKey('attribution') ? 6 : 5):
          final attribution = args.containsKey('attribution')
              ? ConfirmationAttribution.values.asNameMap()[args['attribution']]
              : ConfirmationAttribution.named;
          if (attribution == null) throw _invalidReview;
          final slugs = <String>[];
          for (final tag in tags) {
            if (tag is! String) throw _invalidReview;
            slugs.add(tag);
          }
          await _closure.saveAcknowledgements(
            evaluatorId: actor,
            subjectId: helper,
            beaconId: id,
            expectedEpoch: epoch,
            slugs: slugs,
            attribution: attribution,
          );
        case {
              'action': 'mark',
              'user_id': final String target,
              'on': final bool on,
            }
            when args.length == 5:
          await _closure.setMark(
            userId: actor,
            beaconId: id,
            expectedEpoch: epoch,
            targetId: target,
            on: on,
          );
        case {
              'action': 'support',
              'user_id': final String target,
              'on': final bool on,
            }
            when args.length == 5:
          final released = await _closure.toggleSupport(
            voterId: actor,
            beaconId: id,
            expectedEpoch: epoch,
            targetId: target,
            on: on,
          );
          return {'request_id': id, 'released': released};
        case {'action': 'done' || 'skip'} when args.length == 3:
          final submit = args['action'] == 'done'
              ? _closure.done
              : _closure.skip;
          await submit(voterId: actor, beaconId: id, expectedEpoch: epoch);
        default:
          throw _invalidReview;
      }
      return {'request_id': id};
    } on ClosureException {
      throw _unavailable;
    } on PayloadTooLargeException {
      throw _invalidReview;
    } on ExceptionBase catch (e) {
      if (e.code is CapabilityExceptionCodes) throw _invalidReview;
      rethrow;
    }
  }

  Future<_Json> _revoke(AuthenticatedAgent agent, _Json args) async {
    if (args case {
      'request_id': final String id,
      'user_id': final String user,
      'tag': final String tag,
    } when args.length == 3) {
      try {
        await _routing.revokeAcknowledgement(
          actorId: agent.principal.userId,
          beaconId: id,
          subjectId: user,
          slug: tag,
        );
      } on ExceptionBase catch (e) {
        if (e.code is CapabilityExceptionCodes) throw _invalidReview;
        rethrow;
      }
      return {'request_id': id};
    }
    throw _invalidReview;
  }
}
