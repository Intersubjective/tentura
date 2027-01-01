import 'dart:convert';

import 'package:tentura_root/domain/entity/beacon_hierarchy_owner_summary.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/constellation_field_events_port.dart';
import 'package:tentura_server/domain/port/dashboard_friend_participation_port.dart';
import 'package:tentura_server/domain/port/dashboard_results_port.dart';
import 'package:tentura_server/domain/use_case/dashboard_event_snapshot_case.dart';
import 'package:tentura_server/domain/use_case/dashboard_read_commands_case.dart';

import 'custom_types.dart';
import 'gql_nodel_base.dart';
import 'input/_input_types.dart';
import 'mappers/constellation_gql_maps.dart';
import 'mappers/gql_public_user_maps.dart';
import 'mappers/gql_v2_dto_maps.dart' show beaconHierarchyOwnerSummaryToGqlMap;

final class DashboardFields extends GqlNodeBase {
  const DashboardFields();

  static final _displayed = InputFieldStringList(
    fieldName: 'displayedRequestIds',
  );
  static final _limit = InputFieldInt(fieldName: 'limit');
  static final _continuation = InputFieldString(fieldName: 'continuation');
  static final _eventKey = InputFieldString(fieldName: 'eventKey');
  static final _beaconId = InputFieldString(fieldName: 'beaconId');
  static final _selection = InputFieldString(fieldName: 'selection');
  static final _receipt = InputFieldString(fieldName: 'receipt');
  static final _operationId = InputFieldString(fieldName: 'operationId');

  static String _bounded(String value) {
    if (value.length > kDashboardReadStringLimit || value.trim().isEmpty) {
      throw const IdWrongException(description: 'Invalid Dashboard input');
    }
    return value;
  }

  GraphQLObjectField<dynamic, dynamic> get dashboardEvents =>
      GraphQLObjectField(
        'dashboardEvents',
        gqlTypeDashboardEventSnapshot.nonNullable(),
        arguments: [_displayed.fieldNullable, _continuation.fieldNullable],
        resolve: (_, args) async {
          final viewer = getCredentials(args).sub;
          final cursor = _continuation.fromArgs(args);
          final page = await GetIt.I<DashboardEventSnapshotCase>().readSnapshot(
            displayedRequestIds: _displayed.fromArgs(args) ?? const [],
            continuation: cursor == null ? null : _bounded(cursor),
            viewerId: viewer,
          );
          return dashboardEventSnapshotToGqlMap(page);
        },
      );

  static final _personId = InputFieldString(fieldName: 'personId');

  static int _pageSize(int limit) {
    if (limit < 1 || limit > 50) {
      throw const IdWrongException(description: 'Invalid Dashboard limit');
    }
    return limit;
  }

  // First page is always a preview. Subsequent reads use the same order.
  GraphQLObjectField<dynamic, dynamic> get dashboardFriends =>
      GraphQLObjectField(
        'dashboardFriends',
        gqlTypeDashboardFriendsPage.nonNullable(),
        arguments: [_limit.fieldNullable, _continuation.fieldNullable],
        resolve: (_, args) async {
          final viewer = getCredentials(args).sub;
          final scope = jsonEncode(['friends', viewer]);
          final after = _position(_continuation.fromArgs(args), scope);
          final size = _pageSize(_limit.fromArgs(args) ?? 20);
          final limit = after == null && size > 3 ? 3 : size;
          final rows = await GetIt.I<DashboardFriendParticipationPort>()
              .readFriends(
                viewerId: viewer,
                limit: limit + 1,
                after: after == null
                    ? null
                    : (acceptedAt: after.at, personId: after.id),
              );
          final people = rows.take(limit);
          return {
            'people': [
              for (final p in people)
                {
                  'personId': p.personId,
                  'displayName': p.displayName,
                  'avatarImageId': p.avatarImageId,
                  'representative': _requestMap(p.representative),
                  'additionalCount': p.additionalCount,
                },
            ],
            'continuation': rows.length > limit
                ? _encode(
                    scope,
                    people.last.representative.acceptedAt
                        .toUtc()
                        .toIso8601String(),
                    people.last.personId,
                  )
                : null,
          };
        },
      );

  GraphQLObjectField<dynamic, dynamic> get dashboardFriendRequests =>
      GraphQLObjectField(
        'dashboardFriendRequests',
        gqlTypeDashboardFriendRequestsPage.nonNullable(),
        arguments: [
          _personId.field,
          _limit.fieldNullable,
          _continuation.fieldNullable,
        ],
        resolve: (_, args) async {
          final viewer = getCredentials(args).sub;
          final id = _bounded(_personId.fromArgsNonNullable(args));
          if (id.contains('\x00')) {
            throw const IdWrongException(description: 'Invalid person');
          }
          final scope = jsonEncode(['requests', viewer, id]);
          final after = _position(_continuation.fromArgs(args), scope);
          final page = await GetIt.I<DashboardFriendParticipationPort>()
              .readRequests(
                viewerId: viewer,
                personId: id,
                limit: _pageSize(_limit.fromArgs(args) ?? 20),
                cursor: after == null
                    ? null
                    : (acceptedAt: after.at, beaconId: after.id),
              );
          final next = page.nextCursor;
          return {
            'requests': page.requests.map(_requestMap).toList(),
            'continuation': next == null
                ? null
                : _encode(
                    scope,
                    next.acceptedAt.toUtc().toIso8601String(),
                    next.beaconId,
                  ),
          };
        },
      );

  static Map<String, Object?> _requestMap(DashboardAdmission r) => {
    'beaconId': r.beaconId,
    'title': r.title,
    'authorId': r.authorId,
    'authorName': r.authorName,
    'authorImageId': r.authorImageId,
  };

  GraphQLObjectField<dynamic, dynamic> get dashboardResults =>
      GraphQLObjectField(
        'dashboardResults',
        gqlTypeDashboardResultsPage.nonNullable(),
        arguments: [_limit.fieldNullable, _continuation.fieldNullable],
        resolve: (_, args) async {
          final viewer = getCredentials(args).sub;
          final page = await GetIt.I<DashboardResultsPort>().results(
            viewerId: viewer,
            limit: _limit.fromArgs(args) ?? 20,
            after: switch (_position(_continuation.fromArgs(args), 'results')) {
              null => null,
              final pos => (closedAt: pos.at, beaconId: pos.id),
            },
          );
          return {
            'results': [for (final result in page.results) _resultMap(result)],
            'continuation': page.hasMore
                ? _encode(
                    'results',
                    page.results.last.closedAt.toIso8601String(),
                    page.results.last.beaconId,
                  )
                : null,
          };
        },
      );

  GraphQLObjectField<dynamic, dynamic> get dashboardResultHelpers =>
      GraphQLObjectField(
        'dashboardResultHelpers',
        gqlTypeDashboardHelpersPage.nonNullable(),
        arguments: [_beaconId.field, _continuation.field],
        resolve: (_, args) async {
          final viewer = getCredentials(args).sub;
          final id = _bounded(_beaconId.fromArgsNonNullable(args));
          final (source, user) = _decode(
            'helpers',
            _continuation.fromArgsNonNullable(args),
          );
          if (source != id) {
            throw const IdNotFoundException(
              description: 'Dashboard reference unavailable',
            );
          }
          final page = await GetIt.I<DashboardResultsPort>().helpers(
            viewerId: viewer,
            beaconId: id,
            afterUserId: user,
          );
          return _rosterMap(id, page.people, hasMore: page.hasMore);
        },
      );

  static Map<String, Object?> _resultMap(DashboardResult result) => {
    'beaconId': result.beaconId,
    'title': result.title,
    'closedAt': result.closedAt.toIso8601String(),
    'authorId': result.authorId,
    'authorName': result.authorName,
    'authorImage': switch (result.authorImage) {
      final image? => imagePublicToGqlMap(image),
      null => null,
    },
    'helpers': {
      'total': result.helpers.total,
      ..._rosterMap(
        result.beaconId,
        result.helpers.people,
        hasMore: result.helpers.total > result.helpers.people.length,
      ),
    },
  };

  static Map<String, Object?> _rosterMap(
    String beaconId,
    List<BeaconHierarchyOwnerSummary> people, {
    required bool hasMore,
  }) => {
    'people': people.map(beaconHierarchyOwnerSummaryToGqlMap).toList(),
    'continuation': hasMore
        ? _encode('helpers', beaconId, people.last.id)
        : null,
  };

  // Keysets carry only a position in the order, never permission to read it.
  static String _encode(String kind, String key, String id) =>
      base64Url.encode(utf8.encode(jsonEncode([kind, key, id])));

  static const _invalidCursor = IdWrongException(
    description: 'Invalid Dashboard continuation',
  );

  static (String, String) _decode(String kind, String value) {
    try {
      final data = jsonDecode(utf8.decode(base64Url.decode(_bounded(value))));
      if (data case [final String type, final String key, final String id]
          when type == kind &&
              key.trim().isNotEmpty &&
              id.trim().isNotEmpty &&
              !key.contains('\x00') &&
              !id.contains('\x00')) {
        return (key, id);
      }
    } on FormatException {
      throw _invalidCursor;
    }
    throw _invalidCursor;
  }

  static ({DateTime at, String id})? _position(String? value, String scope) {
    if (value == null) return null;
    final (at, id) = _decode(scope, value);
    final time = DateTime.tryParse(at);
    if (time == null || !time.isUtc || time.toIso8601String() != at) {
      throw _invalidCursor;
    }
    return (at: time, id: id);
  }

  List<GraphQLObjectField<dynamic, dynamic>> get commands => [
    _command(
      'dashboardEventRead',
      [_eventKey],
      (useCase, args, op, viewer) => useCase.readEvent(
        eventKey: _bounded(_eventKey.fromArgsNonNullable(args)),
        operationId: op,
        viewerId: viewer,
      ),
    ),
    _command(
      'dashboardRequestOpen',
      [_beaconId, _selection],
      (useCase, args, op, viewer) => useCase.openRequest(
        beaconId: _bounded(_beaconId.fromArgsNonNullable(args)),
        selection: _bounded(_selection.fromArgsNonNullable(args)),
        operationId: op,
        viewerId: viewer,
      ),
    ),
    _command(
      'dashboardEventsReadAll',
      [_selection],
      (useCase, args, op, viewer) => useCase.markAll(
        selection: _bounded(_selection.fromArgsNonNullable(args)),
        operationId: op,
        viewerId: viewer,
      ),
    ),
    _command(
      'dashboardReadUndo',
      [_receipt],
      (useCase, args, op, viewer) => useCase.undo(
        receipt: _bounded(_receipt.fromArgsNonNullable(args)),
        operationId: op,
        viewerId: viewer,
        requireUnexpiredReceipt: true,
      ),
    ),
  ];

  GraphQLObjectField<dynamic, dynamic> _command(
    String name,
    List<InputFieldString> inputs,
    Future<DashboardReadResult> Function(
      DashboardReadCommandsCase useCase,
      Map<String, dynamic> args,
      String operationId,
      String viewerId,
    )
    execute,
  ) => GraphQLObjectField(
    name,
    gqlTypeDashboardReadResult.nonNullable(),
    arguments: [for (final input in inputs) input.field, _operationId.field],
    resolve: (_, args) async {
      final viewer = getCredentials(args).sub;
      final result = await execute(
        GetIt.I<DashboardReadCommandsCase>(),
        args,
        _operationId.fromArgsNonNullable(args),
        viewer,
      );
      return {'receipt': result.receipt, 'revision': result.revision};
    },
  );
}
