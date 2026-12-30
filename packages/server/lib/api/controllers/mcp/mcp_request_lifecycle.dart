part of 'mcp_request_writes.dart';

const _stagePhoto = 'tentura_request_media_stage';
const _archive = 'tentura_request_archive';
const _unarchive = 'tentura_request_unarchive';

const _helpStatuses = {
  ..._statuses,
  'needs_more_help': BeaconStatus.needsMoreHelp,
};

const _editFields = {
  ..._draftFields,
  'confirm': {'type': 'boolean'},
  'context': _string,
  'tags': _ids,
  'lat': {'type': 'number', 'minimum': -90, 'maximum': 90},
  'long': {'type': 'number', 'minimum': -180, 'maximum': 180},
  'address_label': _string,
  'is_discoverable': {'type': 'boolean'},
};

extension _LifecycleWrites on McpRequestWrites {
  Map<String, McpPrincipalTool> get _lifecycleWrites => {
    _stagePhoto: _privateRequestTool(
      _stagePhoto,
      'Stage a private inline Request image',
      _stage,
      fields: const {'file': mcpInlineFileSchema},
      resultFields: const {'image_id': _string},
    ),
    'tentura_request_media_set': _responseTool(
      'Replace all ordered Request photos and cover, deleting omitted photos',
      fields: const {
        'image_ids': _ids,
        'cover_image_id': _string,
        'cover_source': {
          'enum': ['photo', 'symbol'],
        },
      },
      requiredFields: const ['image_ids', 'cover_source'],
      negative: true,
      respond: _setMedia,
    ),
    'tentura_request_media_append': _responseTool(
      'Append only new staged Request photos, preserving existing photos and cover unless a new cover is chosen',
      fields: const {'image_ids': _ids, 'cover_image_id': _string},
      requiredFields: const ['image_ids'],
      negative: true,
      respond: (owner, id, args) => _setMedia(owner, id, {
        ...args,
        'cover_source': 'photo',
      }, append: true),
    ),
    'tentura_request_edit': _tool(
      'Edit my published Request; replace timing as a group',
      _editFields,
      const ['request_id'],
      _patch,
    ),
    for (final name in [_archive, _unarchive])
      name: _privateRequestTool(
        name,
        name == _archive
            ? 'Archive in my own My Work'
            : 'Restore to my active My Work',
        (owner, id, _) async {
          if (!await _setArchived(owner, id, archived: name == _archive)) {
            throw _unavailable;
          }
          return {'request_id': id};
        },
      ),
    'tentura_request_status_set': _responseTool(
      'Set the help status of my open Request',
      fields: {
        'status': {'enum': _helpStatuses.keys.toList()},
      },
      requiredFields: const ['status'],
      respond: (owner, id, args) =>
          _setHelpStatus(owner, id, _helpStatuses[args['status']]),
    ),
    'tentura_request_cancel': _responseTool(
      'Cancel my open Request if nobody ever committed',
      negative: true,
      respond: (owner, id, _) =>
          _beacons.beaconCancel(beaconId: id, userId: owner),
    ),
    'tentura_request_delete': _responseTool(
      'Delete my published Request if nobody ever committed',
      negative: true,
      respond: (owner, id, _) => _beacons.deleteByIdDeferringCleanup(
        beaconId: id,
        userId: owner,
        scope: BeaconDeletionScope.publishedRequest,
      ),
    ),
    for (final finish in [false, true])
      (finish
          ? 'tentura_request_close_now'
          : 'tentura_request_extend'): _responseTool(
        finish
            ? 'Finish my current Final check now'
            : 'Extend my current Final check by seven days',
        negative: finish,
        fields: const {
          'expected_epoch': {'type': 'integer', 'minimum': 1},
        },
        requiredFields: const ['expected_epoch'],
        respond: (owner, id, args) {
          final epoch = args['expected_epoch'];
          if (epoch is! int || epoch < 1) {
            throw const FormatException('Expected epoch');
          }
          final act = finish ? _closure.closeNow : _closure.extend;
          return act(authorId: owner, beaconId: id, expectedEpoch: epoch);
        },
      ),
  };

  McpPrincipalTool _privateRequestTool(
    String name,
    String title,
    Future<_Json> Function(String, String, _Json) write, {
    _Json fields = const {},
    _Json resultFields = const {},
  }) => _tool(
    title,
    {'operation_id': _string, 'request_id': _string, ...fields},
    ['operation_id', 'request_id', ...fields.keys],
    (agent, args) async {
      final id = args['request_id'];
      final operation = args['operation_id'];
      if (id is! String ||
          operation is! String ||
          args.length != 2 + fields.length ||
          !fields.keys.every(args.containsKey)) {
        throw const FormatException('Invalid private Request write');
      }
      final owner = agent.principal.userId;
      final key = AgentOperationKey(
        grantId: agent.principal.grantId,
        tool: name,
        operationId: operation,
      );
      final result = await _work.run(
        actorUserId: owner,
        action: () => runMcpPrivateWrite(
          _operations,
          key,
          args,
          (_) async => AgentOperationResult(await write(owner, id, args)),
        ),
      );
      // JSONB does not preserve key order. Render the same text on replay.
      return {
        for (final field in ['request_id', ...resultFields.keys])
          field: result.fields[field],
      };
    },
    outward: false,
    resultFields: resultFields,
  );

  Future<_Json> _stage(String owner, String id, _Json args) async {
    final McpInlineFile upload;
    try {
      upload = readMcpInlineFile(args['file']);
    } on FormatException {
      throw const McpPrivateWriteRefusal({
        'code': 'attachment_inline_required',
      });
    }
    try {
      validateRequestPhoto(upload.bytes);
    } on IdWrongException {
      throw const McpPrivateWriteRefusal({'code': 'attachment_not_image'});
    }
    try {
      final staged = await _beacons.stageImage(
        beaconId: id,
        userId: owner,
        imageBytes: Stream.value(upload.bytes),
        buffered: true,
      );
      return {'request_id': id, 'image_id': staged.imageId};
    } on AttachmentLimitReachedException {
      throw const McpPrivateWriteRefusal({'code': 'attachment_limit_reached'});
    }
  }

  Future<void> _setMedia(
    String owner,
    String id,
    _Json args, {
    bool append = false,
  }) async {
    final images = args['image_ids'];
    final cover = args['cover_image_id'];
    final source = BeaconCoverSource.values.firstWhereOrNull(
      (v) => v.name == args['cover_source'],
    );
    const invalid = McpPrivateWriteRefusal({'code': 'invalid_request_media'});
    if (images is! List<Object?> ||
        !images.every((e) => e is String) ||
        cover is! String? ||
        source == null) {
      throw invalid;
    }
    try {
      await _beacons.setMedia(
        beaconId: id,
        userId: owner,
        imageIds: images.whereType<String>().toList(),
        coverImageId: cover,
        coverSource: source.wireValue,
        append: append,
      );
    } on BeaconMediaInvalidException {
      throw invalid;
    } on BeaconImageNotAttachedException {
      throw invalid;
    } on BeaconCoverNotAttachedException {
      throw invalid;
    }
  }

  Future<_Json> _patch(AuthenticatedAgent agent, _Json args) async {
    if (!args.keys.every(_editFields.containsKey)) {
      throw const FormatException('Unexpected Request edit argument');
    }
    const invalid = McpPrivateWriteRefusal({'code': 'invalid_request_update'});
    final id = args['request_id'];
    final lat = args['lat'];
    final long = args['long'];
    final discoverable = args['is_discoverable'];
    final tags = args['tags'];
    if (id is! String ||
        args.length < 2 ||
        args.containsValue(null) ||
        lat is! num? ||
        long is! num? ||
        (lat == null) != (long == null) ||
        (lat != null && lat.abs() > 90) ||
        (long != null && long.abs() > 180) ||
        discoverable is! bool? ||
        tags is! List<Object?>? ||
        (tags != null &&
            !tags.every((tag) => tag is String && !tag.contains(',')))) {
      throw invalid;
    }
    String? text(String field) => switch (args[field]) {
      final String? value => value,
      _ => throw invalid,
    };
    await _edit(
      agent.principal.userId,
      id,
      args.containsKey('title') ? _title(args['title']) : null,
      text('description'),
      draft: false,
      context: text('context'),
      tags: tags?.join(','),
      hero: readMcpHero(args, editable: true),
      timing: _readTiming(args),
      coordinates: lat == null || long == null
          ? null
          : Coordinates(lat: lat.toDouble(), long: long.toDouble()),
      addressLabel: text('address_label'),
      discoverable: discoverable,
    );
    return {'request_id': id};
  }
}
