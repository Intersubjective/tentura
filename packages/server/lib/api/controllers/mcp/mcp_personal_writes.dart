import 'package:clock/clock.dart';

import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/entity/digest_cadence.dart';
import 'package:tentura_server/domain/entity/notification_category.dart';
import 'package:tentura_server/domain/policy/public_user_availability_policy.dart';
import 'package:tentura_server/domain/use_case/notification_preference_case.dart';
import 'package:tentura_server/domain/use_case/trust_preference_case.dart';
import 'package:tentura_server/domain/use_case/user_availability_case.dart';

import '../graphql/input/_input_types.dart' show tryParseCalendarDate;
import 'mcp_post_writes.dart' show mcpInstant;
import 'mcp_registry.dart';

typedef _Json = Map<String, Object?>;

const _string = {'type': 'string'};
const _boolean = {'type': 'boolean'};
const _minute = {'type': 'integer', 'minimum': 0, 'maximum': 1439};
const _instant = {'type': 'string', 'format': 'date-time'};

final _categories = NotificationCategory.values.asNameMap().keys.toList();
final _eventClasses = [
  for (final value in AttentionPreferenceClass.values) value.wireName,
];
final _cadences = DigestCadence.values.asNameMap().keys.toList();
const _locales = ['en', 'ru'];

// UTC-12:00 to UTC+14:00.
const _minTzOffset = -12 * 60;
const _maxTzOffset = 14 * 60;

_Json _names(List<String> allowed) => {
  'type': 'array',
  'items': {'enum': allowed},
};

/// The caller's own cooperation settings. Other people see availability; the
/// notification preferences and automatic quiet are the caller's alone.
enum PersonalWrite {
  availability(
    'tentura_availability_set',
    'Change my availability',
    'profile.write',
    private: false,
  ),
  notifications(
    'tentura_notification_preferences_set',
    'Change my notification preferences',
    'profile.write',
  ),
  noisyWall(
    'tentura_noisy_wall_set',
    'Switch automatic quiet for forwards',
    'trust.write',
  );

  const PersonalWrite(
    this.tool,
    this.title,
    this.scope, {
    this.private = true,
  });

  final String tool;
  final String title;
  final String scope;
  final bool private;

  _Json get _properties => switch (this) {
    availability => const {
      'action': {
        'enum': ['set_limited', 'pause', 'resume'],
      },
      'is_limited': _boolean,
      'resume_on': {
        'type': 'string',
        'format': 'date',
        'description':
            'For pause: YYYY-MM-DD, from tomorrow to 90 days ahead in UTC.',
      },
    },
    notifications => {
      'push_categories': _names(_categories),
      'email_categories': _names(_categories),
      'muted_in_app_event_classes': _names(_eventClasses),
      'quiet_hours_start': _minute,
      'quiet_hours_end': _minute,
      'clear_quiet_hours': _boolean,
      'tz_offset_minutes': const {
        'type': 'integer',
        'minimum': _minTzOffset,
        'maximum': _maxTzOffset,
      },
      'email_digest': {'enum': _cadences},
      'statement_review_digest': _boolean,
      'snooze_until': _instant,
      'clear_snooze': _boolean,
      'lock_screen_safe': _boolean,
      'locale': const {'enum': _locales},
    },
    noisyWall => const {'enabled': _boolean},
  };

  List<String> get _required => switch (this) {
    availability => const ['action'],
    notifications => const [],
    noisyWall => const ['enabled'],
  };

  /// Refuse a malformed change before claiming the operation or asking for
  /// confirmation. Nothing is dropped or defaulted silently.
  void validate(Map<String, Object?> args) {
    switch (this) {
      case availability:
        _availabilityChange(args);
      case notifications:
        _preferenceChange(args);
      case noisyWall:
        _wallChange(args);
    }
  }
}

final personalWrites = {
  for (final write in PersonalWrite.values) write.tool: write,
};

Map<String, McpPrincipalTool> mcpPersonalWrites(
  UserAvailabilityCase availability,
  NotificationPreferenceCase preferences,
  TrustPreferenceCase trust,
) => {
  for (final write in PersonalWrite.values)
    write.tool: (
      title: write.title,
      requiredScopes: [write.scope],
      readOnlyHint: false,
      openWorldHint: !write.private,
      destructiveHint: false,
      inputSchema: {
        'type': 'object',
        'properties': {
          ...write._properties,
          'operation_id': _string,
          if (!write.private) 'confirm': _boolean,
        },
        'required': ['operation_id', ...write._required],
        'additionalProperties': false,
      },
      outputSchema: const {
        'type': 'object',
        'properties': {
          'performed_count': {'type': 'integer'},
        },
        'required': ['performed_count'],
      },
      invoke: (agent, args) async {
        final user = agent.principal.userId;
        switch (write) {
          case PersonalWrite.availability:
            await _availabilityChange(args)(availability, user);
          case PersonalWrite.notifications:
            await _preferenceChange(args)(preferences, user);
          case PersonalWrite.noisyWall:
            await trust.setNoisyWallEnabled(
              actorId: user,
              enabled: _wallChange(args),
            );
        }
        return {'performed_count': 1};
      },
    ),
};

Future<void> Function(UserAvailabilityCase, String) _availabilityChange(
  _Json args,
) => switch (args) {
  {'action': 'set_limited', 'is_limited': final bool limited}
      when args.length == 2 =>
    (cases, user) => cases.setLimited(userId: user, isLimited: limited),
  {'action': 'pause', 'resume_on': final String day} when args.length == 2 =>
    _pause(_date(day)),
  {'action': 'resume'} when args.length == 1 => (cases, user) => cases.resume(
    userId: user,
  ),
  _ => throw const FormatException('Invalid availability change'),
};

Future<void> Function(UserAvailabilityCase, String) _pause(DateTime day) =>
    (cases, user) => cases.pause(userId: user, resumeOn: day);

DateTime _date(String value) =>
    tryParseCalendarDate(value) ??
    (throw const FormatException('Invalid resume_on'));

/// Refuse a pause outside the window the app allows today.
void validateMcpPauseWindow(Map<String, Object?> args) {
  if (args['resume_on'] case final String day
      when UserAvailabilityCase.resumeOnProblem(
            _date(day),
            publicUserAvailabilityTodayUtc(clock.now()),
          ) !=
          null) {
    throw const FormatException('Invalid resume_on');
  }
}

bool _wallChange(_Json args) => switch (args) {
  {'enabled': final bool enabled} when args.length == 1 => enabled,
  _ => throw const FormatException('Expected enabled'),
};

Future<void> Function(NotificationPreferenceCase, String) _preferenceChange(
  _Json args,
) {
  if (!args.keys.every(PersonalWrite.notifications._properties.containsKey)) {
    throw const FormatException('Unexpected notification preference');
  }
  T? field<T>(String name, bool Function(T) valid) {
    if (!args.containsKey(name)) return null;
    final value = args[name];
    if (value is! T || !valid(value)) throw FormatException('Invalid $name');
    return value;
  }

  List<String>? names(String name, List<String> allowed) =>
      field<List<Object?>>(
        name,
        (values) => values.every(allowed.contains),
      )?.whereType<String>().toList();
  int? minute(String name) =>
      field<int>(name, (value) => value >= 0 && value < 1440);
  bool? flag(String name) => field<bool>(name, (_) => true);

  final push = names('push_categories', _categories);
  final email = names('email_categories', _categories);
  final muted = names('muted_in_app_event_classes', _eventClasses);
  final start = minute('quiet_hours_start');
  final end = minute('quiet_hours_end');
  final clearQuietHours = flag('clear_quiet_hours') ?? false;
  final offset = field<int>(
    'tz_offset_minutes',
    (value) => value >= _minTzOffset && value <= _maxTzOffset,
  );
  final digest = field<String>('email_digest', _cadences.contains);
  final reviewDigest = flag('statement_review_digest');
  final snooze = args.containsKey('snooze_until')
      ? mcpInstant(args['snooze_until'])
      : null;
  final clearSnooze = flag('clear_snooze') ?? false;
  final safe = flag('lock_screen_safe');
  final locale = field<String>('locale', _locales.contains);

  // Setting and clearing the same thing has no single meaning, and a clear
  // flag set to false asks for nothing.
  if (clearQuietHours && (start != null || end != null) ||
      clearSnooze && snooze != null) {
    throw const FormatException('Contradictory notification preferences');
  }
  if (!clearQuietHours &&
      !clearSnooze &&
      [
        push,
        email,
        muted,
        start,
        end,
        offset,
        digest,
        reviewDigest,
        snooze,
        safe,
        locale,
      ].every((value) => value == null)) {
    throw const FormatException('Expected a notification preference');
  }
  return (cases, user) => cases.update(
    accountId: user,
    pushCategories: push,
    emailCategories: email,
    mutedInAppEventClasses: muted,
    quietHoursStartMinute: start,
    quietHoursEndMinute: end,
    clearQuietHours: clearQuietHours,
    tzOffsetMinutes: offset,
    emailDigest: digest,
    statementReviewDigest: reviewDigest,
    snoozeUntil: snooze,
    clearSnooze: clearSnooze,
    lockScreenSafe: safe,
    locale: locale,
  );
}
