import 'package:tentura_server/domain/closure/closure_view.dart';

// Both transports use the caller's domain projection. GraphQL resolves missing
// nullable fields as null; MCP omits fields belonging to another role.
Map<String, Object?> closureStateFields(ClosureStateView s) => {
  'epoch': s.epoch,
  'status': s.status.dbValue,
  'role': s.role.name,
  'members': [
    for (final m in s.members)
      {
        'id': m.id,
        'displayName': m.displayName,
        'avatarId': m.avatarId,
        'helpTypes': m.helpTypes,
        'offerText': m.offerText,
        'notInRequest': m.notInRequest,
        'departure': ?m.departure,
      },
  ],
  'outcomes': ?s.outcomes?.entries
      .map((e) => {'helperId': e.key, 'outcome': e.value.name})
      .toList(),
  'split': ?s.split?.entries
      .map((e) => {'helperId': e.key, 'pct': e.value})
      .toList(),
  'mySupport': ?s.mySupport,
  'inCalcText': ?s.inCalcText,
  'myMarks': s.myMarks,
  'closesAt': s.closesAt.toUtc().toIso8601String(),
  'earlyCloseAt': s.earlyCloseAt?.toUtc().toIso8601String(),
  'canCloseNow': ?s.canCloseNow,
  'canReopen': ?s.canReopen,
  'extensionsUsed': ?s.extensionsUsed,
  'story': ?s.story,
};

Map<String, Object?>? closureResultFields(ClosureResultView? r) => r == null
    ? null
    : {
        'outcome': r.outcome.name,
        'band': r.band.name,
        'draftFlag': r.draftFlag.name,
        'marks': r.marks,
        'story': r.story,
        'unjudgedLeaver': r.unjudgedLeaver,
      };
