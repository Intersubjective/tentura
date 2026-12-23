import 'dart:convert';
import 'dart:typed_data';

import 'package:tentura_root/utils/infer_image_mime_from_bytes.dart';

import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/beacon_room_record.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/use_case/agent_bearer_case.dart';
import 'package:tentura_server/domain/use_case/beacon_fact_card_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/utils/id.dart';

import 'mcp_post_writes.dart' show postUnavailable;
import 'mcp_read_output.dart' show mcpDiscussionReadScope;
import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const mcpPostAttachName = 'tentura_post_attachment_add';
const mcpPostDetachName = 'tentura_post_attachment_remove';
const mcpDiscussionAttachName = 'tentura_discussion_attach';
const mcpAttachmentReadName = 'tentura_attachment_read';

const _string = {'type': 'string'};
const _integer = {'type': 'integer'};
const mcpInlineFileSchema = {
  'type': 'object',
  'properties': {
    'name': _string,
    'mime_type': _string,
    'base64': {'type': 'string', 'contentEncoding': 'base64'},
  },
  'required': ['name', 'mime_type', 'base64'],
  'additionalProperties': false,
};
// The attachment fields a write returns to the file's own uploader.
const _attachment = {
  'type': 'object',
  'properties': {
    'id': _string,
    'kind': _integer,
    'mime': _string,
    'sizeBytes': _integer,
    'fileName': _string,
  },
  'required': ['id', 'kind', 'mime', 'sizeBytes', 'fileName'],
};
// A read marks the file name as untrusted text, as tentura_discussion_read does.
const _readAttachment = {
  'type': 'object',
  'properties': {
    'id': _string,
    'kind': _integer,
    'mime': _string,
    'sizeBytes': _integer,
    'fileName': {'type': 'object'},
  },
  'required': ['id', 'kind', 'mime', 'sizeBytes', 'fileName'],
};
const _attached = {
  'type': 'object',
  'properties': {'attachment_id': _string, 'attachment': _attachment},
  'required': ['attachment'],
};

/// A file an agent sends inline, checked where it enters: within the
/// attachment size limit, not empty, and never typed as an image unless its
/// bytes are one.
typedef McpInlineFile = ({String name, String mime, Uint8List bytes});

/// The longest base64 text of a file within the attachment limit.
const _maxBase64Length = (kMaxRoomMessageAttachmentBytes + 2) ~/ 3 * 4;

/// Parses the `file` argument. A malformed value, or a reference such as a
/// link or storage key instead of content, is invalid params; a size outside
/// the limits is a refusal.
McpInlineFile readMcpInlineFile(Object? value, {bool imageOnly = false}) {
  if (value is! Map<String, Object?> ||
      value.length != 3 ||
      value['name'] is! String ||
      value['mime_type'] is! String ||
      value['base64'] is! String) {
    throw const FormatException('Expected file name, mime_type and base64');
  }
  final content = value['base64']! as String;
  if (content.length > _maxBase64Length) throw _tooLarge;
  final Uint8List bytes;
  try {
    bytes = base64Decode(content);
  } on FormatException {
    throw const FormatException('Invalid base64 file content');
  }
  if (bytes.isEmpty) {
    throw const McpPrivateWriteRefusal({'code': 'attachment_empty'});
  }
  if (bytes.length > kMaxRoomMessageAttachmentBytes) throw _tooLarge;
  final declared = (value['mime_type']! as String).trim();
  final isImage = inferImageMimeFromLeadingBytes(bytes) != null;
  if (imageOnly && !isImage) {
    throw const McpPrivateWriteRefusal({'code': 'attachment_not_image'});
  }
  return (
    name: value['name']! as String,
    // Only the bytes make a file an image; the attachment pipeline then
    // types a real image by its bytes, whatever was declared.
    mime: declared.toLowerCase().startsWith('image/') && !isImage
        ? 'application/octet-stream'
        : declared,
    bytes: bytes,
  );
}

const _tooLarge = McpPrivateWriteRefusal({
  'code': 'attachment_too_large',
  'max_bytes': kMaxRoomMessageAttachmentBytes,
});

Map<String, Object?> _uploadRefusal(ExceptionBase error) => switch (error) {
  RateLimitedException(:final retryAfterSeconds) => {
    'code': 'rate_limited',
    'retry_after_seconds': retryAfterSeconds ?? 1,
  },
  AttachmentLimitReachedException() => {
    'code': 'attachment_limit_reached',
    'max_attachments': kMaxRoomMessageAttachments,
  },
  _ => const {},
};

Map<String, Object?> _uploadView(
  ({String id, UploadedRoomAttachment upload}) row,
) => {
  'id': row.id,
  'kind': row.upload.imageId == null
      ? BeaconRoomMessageAttachmentKind.file
      : BeaconRoomMessageAttachmentKind.image,
  'mime': row.upload.mime,
  'sizeBytes': row.upload.sizeBytes,
  'fileName': row.upload.displayName,
};

Map<String, Object?> _messageView(BeaconRoomMessageAttachmentRecord row) => {
  'id': row.id,
  'kind': row.kind,
  'mime': row.mime,
  'sizeBytes': row.sizeBytes,
  'fileName': row.fileName,
};

/// Attributes the file name to its uploader; the read encoder wraps it.
Map<String, Object?> _readView(Map<String, Object?> view, String? authorId) => {
  ...view,
  'fileName': {'text': view['fileName'], 'authorId': authorId, 'author': null},
};

/// Media of Post drafts, discussion messages and Facts, through the app's own
/// attachment services. Content travels inline as bounded base64; results
/// never carry a storage location.
Map<String, McpPrincipalTool> mcpMedia(
  PostCase posts,
  BeaconRoomCase room,
  BeaconFactCardCase facts,
  AgentOperationPort operations,
  Future<String?> Function(String attachmentId) postOfDraftAttachment,
) {
  // A refused write leaves no operation behind, so the same operation_id
  // can be retried. A write given [complete] must call it inside its own
  // transaction, so its effect and the finished operation commit together.
  Future<Map<String, Object?>> privateWrite(
    String tool,
    AuthenticatedAgent agent,
    Map<String, Object?> args,
    Future<AgentOperationResult> Function(
      Future<void> Function(AgentOperationResult) complete,
    )
    write, {
    bool completesInTransaction = false,
  }) async {
    final operation = args['operation_id'];
    if (operation is! String) {
      throw const FormatException('Expected operation_id');
    }
    final key = AgentOperationKey(
      grantId: agent.principal.grantId,
      tool: tool,
      operationId: operation,
    );
    final result = await runMcpPrivateWrite(operations, key, args, (
      claim,
    ) async {
      try {
        return await write(
          (result) => operations.complete(key, claim.fence, result),
        );
      } catch (_) {
        await operations.withdraw(key, claim.fence);
        rethrow;
      }
    }, completesInTransaction: completesInTransaction);
    return result.fields;
  }

  Future<Map<String, Object?>> draftView(
    String owner,
    String post,
    String attachmentId,
  ) async => _uploadView(
    await posts.draftAttachment(
      authorId: owner,
      beaconId: post,
      attachmentId: attachmentId,
    ),
  );

  /// Message and draft reads keep their own authorization. A pin can also
  /// make the same bytes readable independently, without granting chat access.
  Future<({Map<String, Object?> attachment, Uint8List bytes})> read(
    AgentPrincipal principal,
    String id,
  ) async {
    final viewer = principal.userId;
    try {
      final (:attachment, :bytes, :authorId) = await room.readMessageAttachment(
        userId: viewer,
        attachmentId: id,
        ownOnly: !principal.effectiveScopes.contains(mcpDiscussionReadScope),
      );
      return (
        attachment: _readView(_messageView(attachment), authorId),
        bytes: bytes,
      );
    } on IdNotFoundException {
      final post = await postOfDraftAttachment(id);
      if (post != null) {
        final (:attachment, :bytes) = await posts.draftAttachmentContent(
          authorId: viewer,
          beaconId: post,
          attachmentId: id,
        );
        return (
          attachment: _readView(_uploadView(attachment), viewer),
          bytes: bytes,
        );
      }
    } on UnauthorizedException {
      // A room-only message can back a Request-visible fact.
    }
    final upload = await facts.attachment(userId: viewer, attachmentId: id);
    return (
      attachment: _readView(_uploadView((id: id, upload: upload)), null),
      bytes: await room.uploadedAttachmentBytes(upload),
    );
  }

  return {
    mcpPostAttachName: (
      title: 'Attach a file to my Post draft',
      requiredScopes: const ['requests.write'],
      readOnlyHint: false,
      openWorldHint: false,
      destructiveHint: false,
      inputSchema: const {
        'type': 'object',
        'properties': {
          'operation_id': _string,
          'post_id': _string,
          'file': mcpInlineFileSchema,
        },
        'required': ['operation_id', 'post_id', 'file'],
        'additionalProperties': false,
      },
      outputSchema: _attached,
      invoke: (agent, args) async {
        final post = args['post_id'];
        if (post is! String || args.length != 3) {
          throw const FormatException('Expected post_id and file');
        }
        final file = readMcpInlineFile(args['file']);
        final owner = agent.principal.userId;
        try {
          final fields = await privateWrite(
            mcpPostAttachName,
            agent,
            args,
            (complete) async {
              AgentOperationResult saved(String id) =>
                  AgentOperationResult({'attachment_id': id});
              return saved(
                await posts.addDraftAttachment(
                  authorId: owner,
                  beaconId: post,
                  bytes: Stream.value(file.bytes),
                  filename: file.name,
                  mimeType: file.mime,
                  beforeCommit: (id) => complete(saved(id)),
                ),
              );
            },
            completesInTransaction: true,
          );
          final id = fields['attachment_id']! as String;
          return {
            'attachment_id': id,
            'attachment': await draftView(owner, post, id),
          };
        } on ExceptionBase catch (error) {
          final refusal = _uploadRefusal(error);
          throw refusal.isEmpty
              ? postUnavailable
              : McpPrivateWriteRefusal(refusal);
        }
      },
    ),
    mcpPostDetachName: (
      title: 'Remove a file from my Post draft',
      requiredScopes: const ['requests.write'],
      readOnlyHint: false,
      openWorldHint: false,
      destructiveHint: false,
      inputSchema: const {
        'type': 'object',
        'properties': {
          'operation_id': _string,
          'post_id': _string,
          'attachment_id': _string,
        },
        'required': ['operation_id', 'post_id', 'attachment_id'],
        'additionalProperties': false,
      },
      outputSchema: const {
        'type': 'object',
        'properties': {'post_id': _string, 'attachment_id': _string},
        'required': ['post_id', 'attachment_id'],
      },
      invoke: (agent, args) async {
        final post = args['post_id'];
        final attachment = args['attachment_id'];
        if (post is! String || attachment is! String || args.length != 3) {
          throw const FormatException('Expected post_id and attachment_id');
        }
        try {
          return await privateWrite(mcpPostDetachName, agent, args, (_) async {
            await posts.removeDraftAttachment(
              authorId: agent.principal.userId,
              beaconId: post,
              attachmentId: attachment,
            );
            return AgentOperationResult({
              'post_id': post,
              'attachment_id': attachment,
            });
          });
        } on IdNotFoundException {
          throw const McpPrivateWriteRefusal({
            'code': 'attachment_unavailable',
          });
        } on ExceptionBase {
          throw postUnavailable;
        }
      },
    ),
    mcpDiscussionAttachName: (
      title: 'Attach a file to my discussion message',
      requiredScopes: const ['discussions.write'],
      readOnlyHint: false,
      openWorldHint: true,
      destructiveHint: false,
      inputSchema: const {
        'type': 'object',
        'properties': {
          'operation_id': _string,
          'request_id': _string,
          'message_id': _string,
          'file': mcpInlineFileSchema,
          'confirm': {'type': 'boolean'},
        },
        'required': ['operation_id', 'request_id', 'message_id', 'file'],
        'additionalProperties': false,
      },
      outputSchema: _attached,
      invoke: (agent, args) async {
        final owner = agent.principal.userId;
        try {
          // A completed call answers with the attachment it saved.
          // Only the dispatcher can pass a claim; a submitted value is JSON.
          if (args case {
            'replay': AgentOperationDone(
              result: AgentOperationResult(
                fields: {'attachment_id': final String id},
              ),
            ),
          }) {
            return {
              'attachment_id': id,
              'attachment': _messageView(
                await room.messageAttachment(userId: owner, attachmentId: id),
              ),
            };
          }
          final request = args['request_id'];
          final message = args['message_id'];
          final file = args['file'];
          if (request is! String ||
              message is! String ||
              file is! McpInlineFile ||
              args.length != 3) {
            throw const FormatException('Invalid discussion attachment');
          }
          // Named before the save, so the result reports the row it added.
          final id = generateId('A');
          await room.addMessageAttachment(
            beaconId: request,
            userId: owner,
            messageId: message,
            attachmentBytes: Stream.value(file.bytes),
            attachmentFilename: file.name,
            attachmentMimeType: file.mime,
            attachmentId: id,
          );
          final BeaconRoomMessageAttachmentRecord saved;
          try {
            saved = await room.messageAttachment(
              userId: owner,
              attachmentId: id,
            );
          } on IdNotFoundException {
            // The message already holds this same file; the app saves it
            // once. Refusing rolls this upload back with the operation.
            throw const McpPrivateWriteRefusal({'code': 'attachment_exists'});
          }
          return {'attachment_id': id, 'attachment': _messageView(saved)};
        } on ExceptionBase catch (error) {
          final refusal = _uploadRefusal(error);
          throw McpPrivateWriteRefusal(
            refusal.isEmpty
                ? const {'code': 'discussion_unavailable'}
                : refusal,
          );
        }
      },
    ),
    mcpAttachmentReadName: (
      title: 'Read an attachment I can see, with its content',
      requiredScopes: const ['tentura.read'],
      readOnlyHint: true,
      openWorldHint: false,
      destructiveHint: false,
      inputSchema: const {
        'type': 'object',
        'properties': {'attachment_id': _string},
        'required': ['attachment_id'],
        'additionalProperties': false,
      },
      outputSchema: const {
        'type': 'object',
        'properties': {
          'attachment': _readAttachment,
          'base64': {'type': 'string', 'contentEncoding': 'base64'},
        },
        'required': ['attachment', 'base64'],
      },
      invoke: (agent, args) async {
        final id = args['attachment_id'];
        if (id is! String || args.length != 1) {
          throw const FormatException('Expected attachment_id');
        }
        // Hidden, revoked and unknown attachments are refused alike.
        try {
          final (:attachment, :bytes) = await read(agent.principal, id);
          return {'attachment': attachment, 'base64': base64Encode(bytes)};
        } on ExceptionBase {
          throw const FormatException('Attachment is unavailable');
        }
      },
    ),
  };
}
