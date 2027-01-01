part of 'mcp_tool_help.dart';

// Paths follow inputSchema properties, including fields inside arrays and maps.
// Keep shared entries specific to arguments with the same meaning across tools.
const _common = {
  'act_as': 'Acting puppet user_id from dev_users_list.',
  'confirm':
      'Omit initially. Only after user approval, retry a confirmation '
      'challenge with true, the same operation_id and unchanged inputs.',
  'operation_id':
      'New retry key: 1–128 letters (ASCII), digits, underscores or hyphens. '
      'Reuse only for the same operation.',
  'cursor':
      'Opaque next cursor from this tool with the same filters; omit for the '
      'first page.',
  'limit': 'Page size; default 50.',
  'request_id': 'Request ID from tentura_request_search or tentura_my_work.',
  'confirm_trust_loss':
      'Only after the user explicitly accepts the reported loss of trust, '
      'retry with a new operation_id and set this to true. Separate from confirm.',
  'post_id': 'Chat ID from tentura_post_list or tentura_post_draft.',
  'person_id': 'Person ID from tentura_people_list.',
  'subject_id': 'Account ID from tentura_people_list (kind user).',
  'statement_id': 'ID of my review from tentura_statements_own.',
  'card_id': 'Give feedback card ID from tentura_attention.',
  'invite_id': 'Incoming invitation ID from tentura_my_author_invites.',
  'id': 'Pending invitation ID from tentura_invitations_list.',
  'phantom_id':
      'ID of a saved person not yet on Tentura, from tentura_people_list '
      '(kind phantom).',
  'recipient_id':
      'Account ID on my outgoing edge in tentura_request_forward_tree.',
  'merge_id': 'Account link ID from tentura_request_pending_forwards.',
  'pending_id': 'Pending forward ID from tentura_request_pending_forwards.',
  'reason': 'Explanation for this decision.',
  'expected_epoch': 'Current Final check epoch from tentura_request_review.',
  'base_revision_seq':
      'Current Plan sequence from tentura_request_plan; use 0 for an initial '
      'Plan.',
  'step_id': 'Step ID from tentura_request_plan.',
  'scope': 'discussion = main conversation; questions = Request Questions.',
  'message_id': 'Message ID from tentura_discussion_read.',
  'reply_to_message_id':
      'Message ID from tentura_discussion_read to reply to; omit for a '
      'standalone message.',
  'source_message_id':
      'Optional source message ID from tentura_discussion_read.',
  'fact_id': 'Fact ID from tentura_facts_list.',
  'fact_ids':
      'Up to 20 distinct IDs from tentura_facts_list to copy; omit to copy '
      'none.',
  'visibility':
      '0 = visible beyond Discussion, 1 = participants only. Chat Facts are '
      'participants only.',
  'file': 'One inline file to attach.',
  'file.name': 'File name including extension.',
  'file.mime_type': 'Declared media type; image detection uses the bytes.',
  'file.base64': 'Base64 file content, nonempty and at most 10 MiB decoded.',
  'title': 'Request title.',
  'description': 'Request details explaining the help needed.',
  'start_at': 'Start instant with time zone (ISO 8601).',
  'end_at': 'End instant with time zone (ISO 8601).',
  'deadline_date': 'Due date as YYYY-MM-DD.',
  'hero_color_id':
      'Cover color: blue, green, orange, purple or yellow. Use none to clear; '
      'omit to leave unchanged.',
  'hero_icon_id':
      'Cover symbol: gear, sparkle, sun, heart or music. Use none to clear; '
      'omit to leave unchanged.',
  'tag_id': 'Private tag ID from tentura_tags_list.',
  'glyph': 'Symbol for the tag.',
  'color': 'Tag color palette index.',
  'target_kind': '0 = Request, 1 = Chat, 2 = person.',
  'preview_token':
      'Token returned by this tool on preview. Pass with operation_id to '
      'apply instead of resending the selection.',
  'snapshot_id': 'Layout ID from tentura_field_snapshots.',
  'positions.xUnits': 'Horizontal position in Field units.',
  'positions.yUnits': 'Vertical position in Field units.',
  'links_cursor': 'Next links cursor from this tool; omit for the first page.',
  'links_limit': 'Page size for links; default 50.',
  'media_cursor': 'Next media cursor from this tool; omit for the first page.',
  'media_limit': 'Page size for media; default 50.',
  'owners_cursor':
      'Next owners cursor from this tool; omit for the first page.',
  'owners_limit': 'Page size for owners; default 50.',
  'activity_cursor':
      'Next activity cursor from this tool; omit for the first page.',
  'activity_limit': 'Page size for activity; default 50.',
  'obligations_cursor':
      'Next obligations cursor from this tool; omit for the first page.',
  'obligations_limit': 'Page size for obligations; default 50.',
};

const _catalog = {
  // People and reviews
  'tentura_people_list': _Help(
    'Find people in my Field by name or filter. Returns IDs, names and kinds; '
    'use tentura_person_get for one card.',
    {
      'query':
          'Case-insensitive substring of the contact or display name; omit '
          'for all names.',
      'tag': 'Tag ID from tentura_tags_list; omit for all tags.',
      'kind':
          'user = account, phantom = person added before joining; omit for '
          'both.',
      'status':
          'none = no live invite or merge, live = live invitation, merged = '
          'linked account. Omit for all.',
    },
  ),
  'tentura_person_get': _Help(
    'Open one card from tentura_people_list. Returns visible details such as '
    'name, tags, ties and private note; use tentura_person_statements for '
    'reviews.',
  ),
  'tentura_people_context': _Help(
    'Compare people from tentura_people_list in one call. Returns context per '
    'person; use tentura_person_get for one full card.',
    {
      'person_ids': 'Person IDs from tentura_people_list.',
      'include_profile':
          'Include profile information in the result; false by default.',
    },
  ),
  'tentura_person_statements': _Help(
    'Read visible reviews on a profile from tentura_people_list, mine first. '
    'Use tentura_statement_reviews for reviews awaiting my own decision.',
    {
      'person_id': 'Account ID from tentura_people_list (kind user).',
    },
  ),
  'tentura_statement_shared_requests': _Help(
    'Find Requests eligible to cite in a review of someone from '
    'tentura_people_list. Returns IDs and titles; tentura_request_search does '
    'not check eligibility.',
  ),
  'tentura_statement_submit': _Help(
    'Send a review to a person from tentura_people_list, optionally citing '
    'tentura_statement_shared_requests. Returns a receipt and statement and '
    'revision IDs. Use tentura_statement_edit to revise it; this does not '
    'publish it directly.',
    {
      'text': 'Review text about the named person.',
      'request_id':
          'Eligible Request ID from tentura_statement_shared_requests; omit '
          'for a review without a Request link.',
    },
  ),
  'tentura_statement_edit': _Help(
    'Replace my review and its Request link using IDs from '
    'tentura_statements_own and tentura_statement_shared_requests. Returns a '
    'new revision receipt. The previous approved text remains visible until '
    'the new revision is approved or the previous text is removed.',
    {
      'base_revision_id':
          'Current revisionId from tentura_statements_own; protects against '
          'stale edits.',
      'text': 'Review text about the named person.',
      'request_id':
          'Eligible Request ID from tentura_statement_shared_requests; omit '
          'for a review without a Request link.',
    },
  ),
  'tentura_statements_own': _Help(
    'Check reviews I wrote, including text, status and IDs. For reviews about '
    'me use tentura_statement_reviews.',
  ),
  'tentura_statement_reviews': _Help(
    'Read reviews about me and links to answer in Tentura. Use a revision '
    'from this list to narrow it; tentura_statements_own lists reviews I '
    'wrote.',
    {
      'revision_id':
          'Specific revisionId from tentura_statement_reviews; omit to list '
          'reviews.',
    },
  ),
  'tentura_statement_response': _Help(
    'Read the private return note and decision on my review using a revision '
    'from tentura_statements_own. Use tentura_statement_reviews for incoming '
    'reviews.',
    {
      'revision_id': 'Returned revisionId from tentura_statements_own.',
    },
  ),
  'tentura_statement_withdraw': _Help(
    'Withdraw a review I wrote using tentura_statements_own. Returns the '
    'statement ID. Use tentura_statement_remove for a review on my own '
    'profile.',
  ),
  'tentura_statement_remove': _Help(
    'Take a review about me off my profile using tentura_statement_reviews. '
    'Returns its revision ID; tentura_statement_report instead alerts '
    'moderators.',
    {
      'revision_id': 'Review revisionId from tentura_statement_reviews.',
    },
  ),
  'tentura_statement_report': _Help(
    'Report a review from tentura_statement_reviews or a note from '
    'tentura_statement_response to moderators. Returns the revision ID; use '
    'tentura_statement_remove for profile removal.',
    {
      'revision_id':
          'RevisionId from tentura_statement_reviews or '
          'tentura_statement_response.',
      'kind': 'statement = review itself; response = private return note.',
    },
  ),
  // Finding and creating Requests
  'tentura_my_work': _Help(
    'Check my active or archived work. Returns IDs, titles, status, '
    'obligations, unseen counts and latest events; use tentura_request_search '
    'to find a specific Request.',
    {
      'archived':
          'True selects archived work instead of active work (default false).',
    },
  ),
  'tentura_requests_list': _Help(
    'Browse visible Requests with IDs, titles and my relation. Use '
    'tentura_request_search for filters.',
  ),
  'tentura_request_search': _Help(
    'Find Requests by text, status or my relation. Supply at least one '
    'filter. Returns IDs, titles, statuses and relations; use '
    'tentura_requests_list to browse unfiltered.',
    {
      'query':
          'Search words (first six after normalization); omit to filter '
          'without text.',
      'relation':
          'My role: author = creator, helper = admitted helper, forwarded = '
          'forwarded, steward = coordinator, offered = offered help, context '
          '= context match. Omit for any.',
      'status':
          'open = open, cancelled = cancelled, draft = unpublished, '
          'reviewOpen = Final check, closed = finished, needsMoreHelp = '
          'seeking more helpers, enoughHelp = staffed. Omit for any.',
    },
  ),
  'tentura_request_get': _Help(
    'Open a Request from tentura_request_search for its title and '
    'description. Use tentura_request_state for status, access and allowed '
    'actions.',
  ),
  'tentura_request_state': _Help(
    'Check status and my access on a Request from tentura_request_search. '
    'Returns selected sections too; use tentura_request_get for the text.',
    {
      'expand':
          'Optional sections (default none): media = photos, timing = dates, '
          'obligations = pending duties, permissions = actions, links = '
          'related items, activity = events.',
    },
  ),
  'tentura_request_cover': _Help(
    'Fetch cover photo bytes in base64 for a Request from '
    'tentura_request_search. Use tentura_request_state with media for photo '
    'IDs.',
  ),
  'tentura_request_draft': _Help(
    'Save a private Request for help; omit the ID to start or reuse its '
    'returned ID to edit. Returns request_id for tentura_request_publish. For '
    'a time-limited Chat use tentura_post_draft.',
    {
      'request_id':
          'Existing draft ID from tentura_request_draft; omit to create.',
    },
  ),
  'tentura_request_discard': _Help(
    'Delete a private draft from tentura_request_draft and return its ID. Use '
    'tentura_request_delete for a published Request.',
    {
      'request_id': 'Draft ID from tentura_request_draft.',
    },
  ),
  'tentura_request_publish': _Help(
    'Make my draft from tentura_request_draft live. Returns request_id; '
    'choose recipients separately with tentura_request_share. For a Chat use '
    'tentura_post_publish.',
    {
      'request_id':
          'Draft ID from tentura_request_draft or tentura_request_reuse.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_request_update': _Help(
    'Change text or open/enough-help status on my published Request from '
    'tentura_request_search. Returns its ID; use tentura_request_edit for '
    'timing and location.',
    {
      'status':
          'enough_help = staffed; open = reopen to offers. Omit to keep '
          'status.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_request_edit': _Help(
    'Edit my published Request from tentura_request_search. Returns its ID; '
    'use tentura_request_status_set to change help status. Supply timing '
    'together to replace it.',
    {
      'context': 'Request context; omit to keep the current context.',
      'tags': 'Request tags; omit to keep existing tags.',
      'lat': 'Latitude in degrees; supply with long.',
      'long': 'Longitude in degrees; supply with lat.',
      'address_label': 'Display label for the location; omit to keep it.',
      'is_discoverable':
          'Whether the Request is discoverable; omit to keep the setting.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_request_status_set': _Help(
    'Set how much help my open Request from tentura_request_search needs. '
    'Returns its ID; tentura_request_close ends it instead.',
    {
      'status':
          'enough_help = staffed, open = taking offers, needs_more_help = '
          'explicitly seek more help.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_request_media_stage': _Help(
    'Upload one private photo for a Request from tentura_request_draft or '
    'tentura_request_search. Returns image_id; tentura_request_media_append '
    'attaches it.',
    {
      'file': 'Inline image file, recognized by its bytes.',
      'request_id':
          'Request ID from tentura_request_draft or tentura_request_search.',
    },
  ),
  'tentura_request_media_append': _Help(
    'Add staged photos from tentura_request_media_stage to a Request from '
    'tentura_request_search. Returns its ID. Use tentura_request_media_set to '
    'reorder or remove photos.',
    {
      'image_ids':
          'New staged IDs from tentura_request_media_stage, in order; at most '
          '10 photos total.',
      'cover_image_id':
          'Photo ID from tentura_request_media_stage for a new cover; omit to '
          'keep the current cover.',
      'request_id':
          'Request ID from tentura_request_draft or tentura_request_search.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_request_media_set': _Help(
    'Replace all photos and cover of a Request from tentura_request_search '
    'using tentura_request_state and tentura_request_media_stage IDs. Omitted '
    'photos are deleted. Returns the Request ID; tentura_request_media_append '
    'preserves photos.',
    {
      'image_ids':
          'Ordered IDs from tentura_request_state and '
          'tentura_request_media_stage, up to 10 photos; omitted photos are '
          'deleted.',
      'cover_source':
          'photo = use a photo cover; symbol = use the Request symbol.',
      'cover_image_id': 'Photo ID in image_ids for a photo cover.',
      'request_id':
          'Request ID from tentura_request_draft or tentura_request_search.',
      'operation_id': _optionalKey,
    },
  ),
  // Chats
  'tentura_post_list': _Help(
    'Browse my Chats. Returns Chat IDs and numeric statuses; use '
    'tentura_post_get to see content or tentura_requests_list for Requests.',
  ),
  'tentura_post_get': _Help(
    'Open a Chat from tentura_post_list for its excerpt, images, status and '
    'expiry. Use tentura_post_state for participation.',
  ),
  'tentura_post_state': _Help(
    'Check my participation and available status and expiry for a Chat from '
    'tentura_post_list, including whether I left. Use tentura_post_get for '
    'the excerpt.',
  ),
  'tentura_post_draft': _Help(
    'Draft a private, time-limited Chat. Returns post_id; pass it '
    'again to edit. Use tentura_post_publish to send or tentura_request_draft '
    'to ask for help.',
    {
      'post_id': 'Existing ID from tentura_post_draft; omit for a new draft.',
      'body': 'Draft message text; publication needs text or an attachment.',
      'forward_policy':
          '0 = closed to forwarding, 1 = open. Defaults to open for a new '
          'draft; omitted on edit keeps the setting.',
      'lifetime_hours':
          'Hours from publication to expiry. Omit to retain the draft setting '
          '(default 72).',
    },
  ),
  'tentura_post_attachment_add': _Help(
    'Attach one photo or file to a draft from tentura_post_draft. Returns '
    'attachment ID and metadata. For Request photos use '
    'tentura_request_media_stage.',
  ),
  'tentura_post_attachment_remove': _Help(
    'Detach a file added by tentura_post_attachment_add from '
    'tentura_post_draft. Returns both IDs; use tentura_post_attachment_add to '
    'add a replacement.',
    {
      'attachment_id': 'ID from tentura_post_attachment_add on this draft.',
    },
  ),
  'tentura_post_recipients': _Help(
    'Find eligible recipients for my Chat from tentura_post_draft or '
    'tentura_post_list. Returns IDs and names. For Requests use '
    'tentura_request_forward_candidates.',
  ),
  'tentura_post_publish': _Help(
    'Start a Chat by publishing tentura_post_draft with its files to IDs from '
    'tentura_post_recipients. Returns Chat and root message IDs, expiry and '
    'count. For help use tentura_request_publish.',
    {
      'body': 'Opening message; can be empty only with a draft attachment.',
      'recipient_ids': 'Eligible account IDs from tentura_post_recipients.',
      'notes':
          'Optional object mapping selected recipient IDs to individual '
          'notes, up to 2048 characters each.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_post_first_responses': _Help(
    'List first responder IDs for a Chat from tentura_post_list. Use '
    'tentura_post_recipients to find possible recipients instead.',
  ),
  'tentura_post_leave': _Help(
    'Leave a Chat from tentura_post_list and return the Chat ID. Use '
    'tentura_post_mute to silence notifications without leaving.',
  ),
  'tentura_post_return': _Help(
    'Rejoin a Chat using the Chat ID saved from tentura_post_leave. Returns '
    'the Chat ID; tentura_post_unmute changes only notifications.',
    {
      'post_id': 'Chat ID retained from tentura_post_leave.',
    },
  ),
  'tentura_post_mute': _Help(
    'Silence my notifications for a Chat from tentura_post_list. Returns its '
    'ID. Use tentura_post_leave to leave the Chat.',
    {
      'muted_until':
          'Mute until this instant; omit for a mute without an end time.',
    },
  ),
  'tentura_post_unmute': _Help(
    'Resume notifications for a Chat from tentura_post_list. Returns its ID; '
    'use tentura_post_return if I left.',
  ),
  'tentura_post_pin': _Help(
    'Pin a Chat from tentura_post_list in my list. Returns its ID. Use '
    'tentura_fact_pin to preserve information instead.',
  ),
  'tentura_post_unpin': _Help(
    'Remove my pin on a Chat from tentura_post_list. Returns its ID. Unlike '
    'tentura_post_leave this keeps me in the Chat.',
  ),
  'tentura_post_close': _Help(
    'Close my Chat from tentura_post_list and return its ID. Use '
    'tentura_post_shorten to set an earlier expiry instead.',
  ),
  'tentura_post_shorten': _Help(
    'Move expiry earlier for my Chat from tentura_post_list. Returns its ID; '
    'use tentura_post_close to end it now.',
    {
      'expires_at':
          'New expiry instant, earlier than the current expiry from '
          'tentura_post_state.',
    },
  ),
  'tentura_forwarding_open': _Help(
    'Allow forwarding on my Chat from tentura_post_list and return its ID. '
    'Use tentura_request_share to forward a Request.',
  ),
  'tentura_post_request_candidates': _Help(
    'Check whom to invite when turning a Chat from tentura_post_list into a '
    'Request. Returns user IDs and invitation eligibility; '
    'tentura_post_recipients is for the Chat itself.',
  ),
  'tentura_post_create_request': _Help(
    'Publish a Request from tentura_post_list, optionally inviting '
    'tentura_post_request_candidates and copying tentura_facts_list IDs. '
    'Returns request_id and invitation outcomes. For a private draft use '
    'tentura_request_draft.',
    {
      'invitees':
          'Selected Chat members and optional notes; omit for no invitations.',
      'invitees.user_id': 'UserId from tentura_post_request_candidates.',
      'invitees.note': 'Personal invitation text for this member.',
      'close_post': 'Also close the source Chat (default false).',
      'hero_icon_id':
          'Optional cover symbol: gear, sparkle, sun, heart or music.',
      'hero_color_id':
          'Optional cover color: blue, green, orange, purple or yellow.',
    },
  ),
  // Helpers and participation
  'tentura_request_roster': _Help(
    'List admitted helper IDs for a Request from tentura_request_search. For '
    'pending offers use tentura_request_offers.',
  ),
  'tentura_team_acquaintances': _Help(
    'Find admitted helpers I trust or have worked with on a Request from '
    'tentura_request_search. Returns user IDs; tentura_request_roster '
    'includes unfamiliar helpers too.',
  ),
  'tentura_request_participants': _Help(
    'List discussion participants and their details on a Request from '
    'tentura_request_search. For admitted helpers only use '
    'tentura_request_roster.',
  ),
  'tentura_participant_room_access': _Help(
    'Check one participant from tentura_request_participants on a Request '
    'from tentura_request_search. Returns room access; for my Questions '
    'permissions use tentura_questions_access.',
    {
      'user_id': 'Participant userId from tentura_request_participants.',
    },
  ),
  'tentura_request_member_webs': _Help(
    'See admitted helpers and permitted forward recipients for a Request from '
    'tentura_request_search. For delivery paths use '
    'tentura_request_forward_tree.',
  ),
  'tentura_request_offers': _Help(
    'Inspect visible help offers on a Request from tentura_request_search. '
    'Returns helper IDs and coordination state; use tentura_my_help_offer for '
    'just mine.',
  ),
  'tentura_help_offers': _Help(
    'Get helper IDs and offer statuses on a Request from '
    'tentura_request_search. For roles and access use tentura_request_offers.',
  ),
  'tentura_my_help_offer': _Help(
    'Check my own offer on a Request from tentura_request_search. Returns the '
    'offer or null; use tentura_request_offers for others.',
  ),
  'tentura_candidate_assess': _Help(
    'Evaluate a helper from tentura_request_offers on my Request from '
    'tentura_my_work. Returns offer, familiarity evidence and flags. To find '
    'recipients use tentura_request_forward_candidates.',
    {
      'user_id': 'Helper account ID from tentura_request_offers.',
    },
  ),
  'tentura_offer_help': _Help(
    'Offer my help on a Request from tentura_request_search and return its '
    'ID. To accept someone else’s offer use tentura_offer_accept.',
    {
      'message': 'Optional message with my offer (default empty).',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_offer_withdraw': _Help(
    'Withdraw my offer on a Request from tentura_request_search and return '
    'its ID. To decline before offering use tentura_cant_help.',
    {
      'reason':
          'cannot_do_it = unable, timing = schedule conflict, wrong_fit = '
          'poor match, someone_else = another helper, other = another reason.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_cant_help': _Help(
    'Decline a Request received via tentura_activity_offers and return its '
    'ID. Use tentura_offer_withdraw if I already offered help.',
    {
      'operation_id': _optionalKey,
    },
  ),
  'tentura_offer_accept': _Help(
    'Admit a helper from tentura_request_offers on my Request from '
    'tentura_my_work or keep a backup on standby. Returns request_id; '
    'tentura_offer_decline refuses the offer.',
    {
      'standby':
          'True keeps a backup on standby instead of accepting (default '
          'false).',
      'user_id': 'Helper account ID from tentura_request_offers.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_offer_decline': _Help(
    'Decline one offer from tentura_request_offers on my Request from '
    'tentura_my_work. Returns request_id; tentura_offer_decline_remaining '
    'handles all pending offers.',
    {
      'user_id': 'Helper account ID from tentura_request_offers.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_offer_decline_remaining': _Help(
    'Decline outstanding offers after Enough help on a Request from '
    'tentura_my_work. Returns request_id and count; use tentura_offer_decline '
    'for one.',
    {
      'operation_id': _optionalKey,
    },
  ),
  'tentura_offer_role_label_set': _Help(
    'Set or clear a helper label using tentura_request_offers on a Request '
    'from tentura_my_work. Returns request_id. To grant authority use '
    'tentura_steward_promote.',
    {
      'role_label': 'Short role name; empty to clear.',
      'user_id': 'Helper account ID from tentura_request_offers.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_coordination_response_set': _Help(
    'Respond to an offer from tentura_request_offers on a Request from '
    'tentura_my_work and return request_id. For admission use '
    'tentura_offer_accept.',
    {
      'response_type':
          '0 = useful, 1 = overlaps, 2 = different skill needed, 3 = needs '
          'coordination, 4 = unsuitable.',
      'invite_to_room': 'Invite this person into the discussion.',
      'remove_from_room': 'Remove this person from the discussion.',
      'user_id': 'Helper account ID from tentura_request_offers.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_commitment_release': _Help(
    'Release a helper from tentura_request_roster on a Request from '
    'tentura_my_work and return request_id. Use tentura_member_remove for '
    'removal.',
    {
      'user_id': 'Committed helper from tentura_request_roster.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_member_remove': _Help(
    'Remove a member from tentura_request_participants on a Request from '
    'tentura_my_work and return request_id. For a pending offer use '
    'tentura_offer_decline.',
    {
      'user_id': 'Member userId from tentura_request_participants.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_steward_promote': _Help(
    'Promote a helper from tentura_request_roster on a Request from '
    'tentura_my_work to steward and return request_id. For a label only use '
    'tentura_offer_role_label_set.',
    {
      'user_id': 'Admitted helper from tentura_request_roster.',
      'operation_id': _optionalKey,
    },
  ),
  // Forwarding and inviting to a Request
  'tentura_request_forward_candidates': _Help(
    'Find recipients for a Request from tentura_request_search. Returns IDs '
    'and restrictions or the path to one returned ID. For Chats use '
    'tentura_post_recipients.',
    {
      'candidate_id':
          'ID from an earlier page; returns its path instead of a list.',
      'suggest': 'Include suggestions alongside the list (default false).',
      'query': 'Text for suggestions only; omit to let Tentura suggest.',
    },
  ),
  'tentura_request_share': _Help(
    'Forward a live Request from tentura_request_search to '
    'tentura_request_forward_candidates or saved people from '
    'tentura_people_list. Returns deliveries, pending invite links and skips; '
    'for Chats use tentura_post_publish.',
    {
      'recipients':
          'IDs from tentura_request_forward_candidates or '
          'tentura_people_list. At most 50 people not yet on Tentura.',
      'notes': 'Shared note for all recipients (default empty).',
      'preapprove': 'Grant advance approval where allowed (default false).',
      'operation_id':
          'Retry key: 1–128 ASCII letters, digits, underscores or hyphens. '
          'Generated if omitted. Replay with the same key and inputs for the '
          'current link, even after rotation.',
    },
  ),
  'tentura_request_forward_tree': _Help(
    'Inspect visible delivery edges of a Request from tentura_request_search '
    'or the path to a helper from tentura_request_roster. For my sources only '
    'use tentura_request_inbound_forwards.',
    {
      'helper_id':
          'Active helper userId from tentura_request_roster; omit for the '
          'tree.',
    },
  ),
  'tentura_request_inbound_forwards': _Help(
    'Get senders, notes and times for live forwards to me on a Request from '
    'tentura_activity_offers, newest first. For onward deliveries use '
    'tentura_request_forward_tree.',
  ),
  'tentura_forward_mark_read': _Help(
    'Mark inbound forwards read on a Request from tentura_activity_offers and '
    'return request_id. To answer use tentura_offer_help or '
    'tentura_cant_help.',
  ),
  'tentura_share_update': _Help(
    'Edit my note to a recipient from tentura_request_forward_tree on a '
    'Request from tentura_request_search and return request_id. To retract '
    'use tentura_share_cancel.',
    {
      'note': 'Replacement note to this recipient.',
    },
  ),
  'tentura_share_cancel': _Help(
    'Cancel my forward to a recipient from tentura_request_forward_tree on a '
    'Request from tentura_request_search and return request_id. To revoke '
    'approval only use tentura_share_preapproval_revoke.',
    {
      'operation_id': _optionalKey,
    },
  ),
  'tentura_share_preapproval_revoke': _Help(
    'Revoke unused approval for a recipient from tentura_request_forward_tree '
    'on a Request from tentura_request_search. Returns request_id; '
    'tentura_share_cancel also retracts the share.',
  ),
  'tentura_request_pending_forwards': _Help(
    'Check pending deliveries and linked account offers for a Request from '
    'tentura_request_search. Returns IDs and states. For delivered forwards '
    'use tentura_request_forward_tree.',
  ),
  'tentura_offered_forward_confirm': _Help(
    'Send a saved Request from tentura_request_search to the linked account '
    'identified by tentura_request_pending_forwards. Returns pending_id; '
    'tentura_offered_forward_cancel dismisses without sending.',
  ),
  'tentura_offered_forward_cancel': _Help(
    'Dismiss the Activity prompt from tentura_request_pending_forwards and '
    'return pending_id. Use tentura_offered_forward_confirm to send instead.',
  ),
  'tentura_request_invite_candidates': _Help(
    'List Chat members and eligibility for an invitation to a grown Request '
    'from tentura_post_create_request. For ordinary forwarding use '
    'tentura_request_forward_candidates.',
  ),
  'tentura_author_invite_create': _Help(
    'Invite a former Chat member from tentura_request_invite_candidates to my '
    'Request from tentura_post_create_request with advance approval. Returns '
    'outcome and invite ID; for forwarding use tentura_request_share.',
    {
      'user_id': 'Account from tentura_request_invite_candidates.',
      'note': 'Personal invitation note; omit for none.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_request_author_invites': _Help(
    'Track invitations I sent for a Request from tentura_my_work. Returns '
    'IDs, invitees and statuses; for received invitations use '
    'tentura_my_author_invites.',
  ),
  'tentura_my_author_invites': _Help(
    'Find pending invitations from Request authors. Returns invitation and '
    'Request IDs, inviter and note. For signup links use '
    'tentura_invitations_list.',
  ),
  'tentura_author_invite_accept': _Help(
    'Join via tentura_my_author_invites and return invitation ID, Request ID '
    'and status. Without an invitation use tentura_offer_help.',
    {
      'operation_id': _optionalKey,
    },
  ),
  'tentura_author_invite_decline': _Help(
    'Decline an invitation from tentura_my_author_invites and return '
    'invitation ID, Request ID and status. For a forward use '
    'tentura_cant_help.',
    {
      'operation_id': _optionalKey,
    },
  ),
  'tentura_author_invite_revert_decline': _Help(
    'Undo my decline using the ID from tentura_author_invite_decline. Returns '
    'invitation ID, Request ID and status; tentura_author_invite_accept '
    'joins.',
    {
      'invite_id':
          'Save the invite_id returned by tentura_author_invite_decline.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_author_invite_withdraw': _Help(
    'Withdraw an invitation I sent via tentura_request_author_invites and '
    'return both IDs and status. For forwards use tentura_share_cancel.',
    {
      'invite_id': 'Sent inviteId from tentura_request_author_invites.',
      'operation_id': _optionalKey,
    },
  ),
  // Signup and linking
  'tentura_invites_prepare': _Help(
    'Prepare personal signup links for saved people from tentura_people_list, '
    'optionally sharing a Request from tentura_request_search. Returns links '
    'or skip reasons, not messages sent. For an ordinary invitation use '
    'tentura_invitation_create.',
    {
      'person_ids':
          'My saved person IDs (kind phantom) from tentura_people_list.',
      'request_id':
          'Optional Request ID from tentura_request_search to share on '
          'signup; drafts are not delivered.',
      'operation_id':
          'Retry key: 1–128 ASCII letters, digits, underscores or hyphens. '
          'Generated if omitted. Replay with the same key and inputs for the '
          'current link, even after rotation.',
    },
  ),
  'tentura_invitation_create': _Help(
    'Create an ordinary signup invitation without sending it. Returns its ID; '
    'for named people saved in my Field use tentura_invites_prepare.',
    {
      'addressee_name':
          'Private label, 3 to 32 characters after trimming; blank for no '
          'label.',
    },
  ),
  'tentura_invitations_list': _Help(
    'List my pending and accepted invitations, IDs and ordinary lifetime. For '
    'one pending invitation use tentura_invitation_get.',
  ),
  'tentura_invitation_get': _Help(
    'Check one pending invitation from tentura_invitations_list. Returns name '
    'and dates; use tentura_my_author_invites for Request invitations.',
  ),
  'tentura_invitation_update': _Help(
    'Rename my pending invitation from tentura_invitations_list and return '
    'its ID. To revoke use tentura_invitation_delete.',
    {
      'addressee_name': 'New private label, 3 to 32 characters after trimming.',
    },
  ),
  'tentura_invitation_delete': _Help(
    'Revoke my pending invitation from tentura_invitations_list and return '
    'its ID. For personal link rotation use tentura_phantom_invite_rotate.',
  ),
  'tentura_invitation_accept': _Help(
    'Consume an invitation and connect with its issuer. Returns the ID from '
    'the received invitation (tentura_invitation_create), not a Request '
    'invite from tentura_my_author_invites.',
    {
      'id': 'Invitation ID supplied by the issuer, not my own invitations.',
    },
  ),
  'tentura_phantom_invite_rotate': _Help(
    'Invalidate the personal link for a saved person from '
    'tentura_people_list. Returns ID and new code; tentura_invites_prepare '
    'reuses live links.',
  ),
  'tentura_phantom_link': _Help(
    'Propose linking a saved person and an account from tentura_people_list. '
    'Returns the saved ID. For an incoming proposal use '
    'tentura_phantom_link_proposal_answer.',
    {
      'user_id': 'Matching account ID from tentura_people_list (kind user).',
    },
  ),
  'tentura_phantom_unmerge': _Help(
    'Undo a link or withdraw a proposal for a person from '
    'tentura_people_list. Returns their ID. To dismiss a suggestion use '
    'tentura_phantom_hint_dismiss.',
  ),
  'tentura_phantom_hint_dismiss': _Help(
    'Dismiss a suggested match between a saved person and an account from '
    'tentura_people_list. Returns the saved ID. To propose it use '
    'tentura_phantom_link.',
    {
      'user_id': 'Matching account ID from tentura_people_list (kind user).',
    },
  ),
  'tentura_joiner_review': _Help(
    'Inspect map owners and link proposals concerning me. Returns separately '
    'paged owners and proposals with IDs. For invitations use '
    'tentura_invitations_list.',
  ),
  'tentura_joiner_review_acknowledge': _Help(
    'Acknowledge owners and dismiss proposals from tentura_joiner_review '
    'without answering. Returns my ID. Use '
    'tentura_phantom_link_proposal_answer for a decision.',
    {
      'proposal_ids':
          'Reviewed pendingProposals IDs from tentura_joiner_review.',
      'owner_ids': 'Reviewed owners IDs from tentura_joiner_review.',
    },
  ),
  'tentura_phantom_link_proposal_answer': _Help(
    'Decide a proposal from tentura_joiner_review and return its ID. To '
    'dismiss without deciding use tentura_joiner_review_acknowledge.',
    {
      'id': 'Pending proposal ID from tentura_joiner_review.',
      'answer': 'confirm = agree to the link, decline = refuse it.',
    },
  ),
  'tentura_phantom_link_proposal_remove_me': _Help(
    'Remove me from other people’s maps and return my ID. For a single '
    'proposal use tentura_phantom_link_proposal_answer.',
  ),
  'tentura_phantom_hidden_entries': _Help(
    'List shared entries I hid, including IDs for tentura_phantom_unhide. For '
    'hidden Field items use tentura_field_hidden_items.',
  ),
  'tentura_phantom_unhide': _Help(
    'Restore an entry from tentura_phantom_hidden_entries and return its ID. '
    'To copy it use tentura_phantom_add_to_my_map.',
    {
      'phantom_id': 'Hidden entry ID from tentura_phantom_hidden_entries.',
    },
  ),
  'tentura_phantom_hide': _Help(
    'Hide a shared person from tentura_field_get on my map and return the ID. '
    'To ask the owner to remove it use tentura_phantom_request_removal.',
    {
      'phantom_id': 'Shared person ID from tentura_field_get.',
    },
  ),
  'tentura_phantom_request_removal': _Help(
    'Ask the owner to remove a shared entry from tentura_field_get and return '
    'its ID. To hide it just for me use tentura_phantom_hide.',
    {
      'phantom_id': 'Shared person ID from tentura_field_get.',
    },
  ),
  'tentura_phantom_add_to_my_map': _Help(
    'Copy only the shared name from tentura_field_get and return the new ID. '
    'To also prepare a link use tentura_phantom_invite_from_shared.',
    {
      'phantom_id': 'Shared person ID from tentura_field_get.',
    },
  ),
  'tentura_phantom_invite_from_shared': _Help(
    'Copy a shared person from tentura_field_get and prepare a personal link. '
    'Returns ID and code; tentura_phantom_add_to_my_map only copies the name.',
    {
      'phantom_id': 'Shared person ID from tentura_field_get.',
    },
  ),
  // Request lifecycle, hierarchy and Final check
  'tentura_request_archive': _Help(
    'Move a Request from tentura_my_work to my archive and return its ID. To '
    'end it use tentura_request_close.',
  ),
  'tentura_request_unarchive': _Help(
    'Restore a Request from archived tentura_my_work and return its ID. To '
    'resume during Final check use tentura_request_reopen.',
  ),
  'tentura_request_cancel': _Help(
    'Cancel my open Request from tentura_my_work if nobody ever committed. '
    'Returns request_id. With commitments use tentura_request_close.',
    {
      'operation_id': _optionalKey,
    },
  ),
  'tentura_request_delete': _Help(
    'Delete my published Request from tentura_my_work if nobody ever '
    'committed. Returns request_id. For a draft use tentura_request_discard.',
    {
      'operation_id': _optionalKey,
    },
  ),
  'tentura_request_close': _Help(
    'Close my Request from tentura_my_work or cancel it if nobody ever '
    'committed. Returns ID and status. To finish Final check use '
    'tentura_request_close_now.',
    {
      'success_confirmed':
          'Explicitly confirm success on closing (default false); distinct '
          'from authorizing the write.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_request_reopen': _Help(
    'Reopen my Request from tentura_my_work during Final check. Returns ID '
    'and status; tentura_request_extend keeps it in Final check.',
    {
      'operation_id': _optionalKey,
    },
  ),
  'tentura_request_close_now': _Help(
    'Finish Final check for my Request using the ID and epoch from '
    'tentura_request_review. Returns request_id; tentura_request_close starts '
    'closure instead.',
    {
      'operation_id': _optionalKey,
    },
  ),
  'tentura_request_extend': _Help(
    'Extend Final check for my Request using the ID and epoch from '
    'tentura_request_review. Returns request_id; tentura_request_reopen '
    'resumes work.',
    {
      'operation_id': _optionalKey,
    },
  ),
  'tentura_request_review': _Help(
    'Read Final check on a Request from tentura_my_work. Returns epoch, '
    'members, decisions and my result. For profile reviews use '
    'tentura_person_statements.',
  ),
  'tentura_request_review_act': _Help(
    'Record one Final check decision with the Request ID, epoch and member '
    'IDs from tentura_request_review. Returns request_id and any support '
    'release. For profile reviews use tentura_statement_submit.',
    {
      'action':
          'outcome = rate completion, story = save account, split = allocate '
          'shares, acknowledge = recognize a helper, mark = toggle mark, '
          'support = toggle support, done = submit, skip = pass.',
      'user_id':
          'Member from tentura_request_review for outcome, acknowledge, mark '
          'or support.',
      'outcome':
          'done = completed, notDone = incomplete, cantJudge = unsure, clear '
          '= remove rating.',
      'body': 'Story text for the story action.',
      'split':
          'List each member once with their share; empty clears the split.',
      'split.user_id': 'Member ID from tentura_request_review.',
      'split.pct': 'Member’s percentage share.',
      'on': 'True adds a mark or support; false removes it.',
      'attribution':
          'named = credit me (default); anonymous = hide my name on the '
          'acknowledgement.',
    },
  ),
  'tentura_request_hierarchy_capabilities': _Help(
    'Check whether I can list or create child Requests for a Request from '
    'tentura_request_search. Returns permissions and denial code. For '
    'children use tentura_request_descendants.',
  ),
  'tentura_request_descendants': _Help(
    'List direct children of a Request from tentura_request_search, newest '
    'first. Reuse child IDs to go deeper. For the reverse link use '
    'tentura_request_parent.',
    {
      'group':
          'active = ongoing (default), finished = ended, deleted = removed '
          'children.',
    },
  ),
  'tentura_request_child_preview': _Help(
    'Preview a published child from tentura_request_descendants. Returns '
    'title, status, owner, helper count and description; for permissions use '
    'tentura_request_state.',
  ),
  'tentura_request_parent': _Help(
    'Find the parent of a Request from tentura_request_search. Returns link '
    'state and visible parent details including whether it is a Chat. For '
    'children use tentura_request_descendants.',
  ),
  'tentura_request_promotion_source': _Help(
    'Preview a Discussion message from tentura_discussion_read on a Request '
    'from tentura_request_search before creating a child. Returns source ID, '
    'text preview and author. Use tentura_request_create_child to create it.',
  ),
  'tentura_request_create_child': _Help(
    'Start a child of a Request from tentura_request_search, optionally '
    'citing tentura_discussion_read and copying tentura_facts_list entries. '
    'Returns Request and copied Fact IDs. For an independent draft use '
    'tentura_request_reuse.',
    {
      'parent_request_id':
          'Parent ID from tentura_request_search; check '
          'tentura_request_hierarchy_capabilities first.',
      'hero_icon_id':
          'Optional cover symbol: gear, sparkle, sun, heart or music.',
      'hero_color_id':
          'Optional cover color: blue, green, orange, purple or yellow.',
    },
  ),
  'tentura_request_reuse': _Help(
    'Save a private draft based on a Request from tentura_request_search, '
    'optionally copying tentura_request_plan steps and tentura_facts_list '
    'entries. Returns draft and copied Fact IDs. For a child use '
    'tentura_request_create_child.',
    {
      'source_request_id': 'Original Request ID from tentura_request_search.',
      'copy_plan': 'Copy the source Plan (default false).',
      'step_times': 'Optional step schedule overrides for the copied Plan.',
      'step_times.step_id': 'Source step ID from tentura_request_plan.',
      'step_times.start_at': 'Replacement start instant.',
      'step_times.end_at': 'Replacement end instant.',
    },
  ),
  // Plans
  'tentura_request_plan': _Help(
    'Inspect a Request from tentura_my_work or one step from this result. '
    'Returns steps, members, revisions, permissions and links. For history '
    'use tentura_request_plan_revisions.',
    {
      'step_id': 'Step ID from tentura_request_plan; omit for all steps.',
    },
  ),
  'tentura_request_plan_revisions': _Help(
    'List Plan history and names for a Request from tentura_my_work, newest '
    'first. Use tentura_request_plan_revision for one snapshot.',
  ),
  'tentura_request_plan_revision': _Help(
    'Read one Plan snapshot on a Request from tentura_my_work by sequence '
    'from tentura_request_plan_revisions. Returns steps, kind and date. For '
    'current steps use tentura_request_plan.',
    {
      'seq': 'Historical sequence from tentura_request_plan_revisions.',
    },
  ),
  'tentura_request_plan_save': _Help(
    'Replace the Plan on a Request from tentura_my_work using '
    'tentura_request_plan IDs and revision. Omitted steps are removed. '
    'Returns outcome and revision or conflicts. To tick a step use '
    'tentura_request_plan_step_done.',
    {
      'steps':
          'Complete ordered Plan; omitted fields on retained steps keep their '
          'values.',
      'steps.id':
          'Reuse the step ID from tentura_request_plan or assign PS plus 12 '
          'lowercase hex digits for a new step.',
      'steps.title': 'Step title; supply for new steps.',
      'steps.description': 'Step details.',
      'steps.assigneeId':
          'Member ID from tentura_request_plan; null clears assignment.',
      'steps.startAt': 'Start instant; null clears it.',
      'steps.endAt': 'End instant; null clears it.',
      'comment': 'Revision note (default empty).',
    },
  ),
  'tentura_request_plan_restore': _Help(
    'Restore a Plan revision from tentura_request_plan_revisions on a Request '
    'from tentura_my_work as a new revision. Returns outcome and revision or '
    'conflicts. For manual edits use tentura_request_plan_save.',
    {
      'from_seq': 'Revision to restore from tentura_request_plan_revisions.',
    },
  ),
  'tentura_request_plan_step_done': _Help(
    'Toggle completion of a step from tentura_request_plan on a Request from '
    'tentura_my_work and return request_id. To acknowledge changes use '
    'tentura_request_plan_ack.',
    {
      'done': 'True marks done; false undoes completion.',
    },
  ),
  'tentura_request_plan_step_cant_make': _Help(
    'Report a scheduling problem with a step from tentura_request_plan on a '
    'Request from tentura_my_work. Returns outcome and revision or conflicts. '
    'To send a message use tentura_discussion_post.',
    {
      'option':
          'reschedule = change times, handover = reassign, chat = discuss '
          'without posting a message.',
      'newStartAt': 'New start instant for reschedule.',
      'newEndAt': 'New end instant for reschedule.',
      'toUserId':
          'New assignee from tentura_request_plan members for handover.',
    },
  ),
  'tentura_request_plan_ack': _Help(
    'Acknowledge Plan changes on a Request from tentura_my_work through a '
    'sequence from tentura_request_plan and return request_id. Unlike '
    'tentura_request_plan_step_done this completes no steps.',
    {
      'upto_seq':
          'Sequence from tentura_request_plan through which to acknowledge '
          'changes.',
    },
  ),
  // Discussion and Questions
  'tentura_questions_access': _Help(
    'Check my Questions permissions and counts for a Request from '
    'tentura_request_search without reading messages. To read use '
    'tentura_discussion_read.',
  ),
  'tentura_questions_ban': _Help(
    'Ban an account from tentura_discussion_read from Questions on a Request '
    'from tentura_my_work and return request_id. For removal from the team '
    'use tentura_member_remove.',
    {
      'user_id':
          'Account ID of a Questions author from tentura_discussion_read.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_questions_unban': _Help(
    'Lift a Questions ban on a Request from tentura_my_work using the account '
    'ID saved when calling tentura_questions_ban. Returns request_id. Use '
    'tentura_questions_access to check my own access.',
    {
      'user_id': 'Account ID previously passed to tentura_questions_ban.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_discussion_read': _Help(
    'Read messages on a Request from tentura_request_search or look up one '
    'returned message ID. Returns message items, including available poll and '
    'baton data. For readers use tentura_discussion_watermarks.',
    {
      'message_id':
          'ID from tentura_discussion_read or tentura_discussion_post; omit '
          'for a page of history.',
    },
  ),
  'tentura_discussion_watermarks': _Help(
    'Check how far Discussion members have read on a Request from '
    'tentura_request_search. Returns member watermarks. For update readers '
    'use tentura_request_update_seen_by.',
  ),
  'tentura_discussion_post': _Help(
    'Send or edit a message on a Request from tentura_request_search. Use '
    'tentura_discussion_read for messages and authors, tentura_fact_get for '
    'quotes. Returns message_id. For polls use tentura_discussion_act.',
    {
      'message_id':
          'My editable message from tentura_discussion_read; omit to send a '
          'new one.',
      'body': 'Full message text, including any mentions.',
      'quoted_fact_id':
          'Fact ID from tentura_fact_get; only for new Discussion messages, '
          'with revision.',
      'quoted_fact_revision_seq':
          'Matching revisionSeq from tentura_fact_get, at most 2147483647.',
      'mentions': 'Explicit mentions in the body (default none on creation).',
      'mentions.user_id':
          'Mentioned account from tentura_request_participants.',
      'mentions.offset': 'Start offset in the message body.',
      'mentions.length': 'Length of the mention in the message body.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_discussion_delete': _Help(
    'Delete a message from tentura_discussion_read on a Request from '
    'tentura_request_search. Returns message_id; to edit use '
    'tentura_discussion_post.',
    {
      'operation_id': _optionalKey,
    },
  ),
  'tentura_discussion_attach': _Help(
    'Add one file to a message from tentura_discussion_post on a Request from '
    'tentura_request_search. Returns attachment ID and metadata. For Chat '
    'drafts use tentura_post_attachment_add.',
  ),
  'tentura_discussion_act': _Help(
    'Act on a Request from tentura_my_work using tentura_discussion_read '
    'message, poll or baton IDs and tentura_request_participants accounts. '
    'Returns created IDs, count, read time or current line. To send plain '
    'text use tentura_discussion_post.',
    {
      'action':
          'react = toggle emoji, poll_create = ask, poll_vote = answer, '
          'baton_create = start handoff, baton_update = edit handoff, '
          'baton_cancel = cancel handoff, baton_respond = volunteer or '
          'decline, baton_partner_respond = answer partner, baton_select = '
          'choose taker, mark_read = mark Discussion read, now_line = edit '
          'current line, semantic_done = mark message handled.',
      'message_id':
          'Target from tentura_discussion_read for react or semantic_done.',
      'emoji': 'Reaction symbol for react.',
      'scope':
          'For react: discussion = main conversation (default), questions = '
          'Request Questions.',
      'question': 'Poll question for poll_create.',
      'variants': 'Nonblank answer labels for poll_create.',
      'poll_type':
          'single = one answer (default), multiple = several answers, range = '
          'scored choice.',
      'is_anonymous': 'Create an anonymous poll (default true).',
      'allow_revote': 'Allow changing votes (default true).',
      'polling_id':
          'Poll ID returned by poll_create or tentura_discussion_read.',
      'variant_ids':
          'Selected answer IDs from the poll in tentura_discussion_read; '
          'exactly one for single.',
      'score': 'Optional range poll score, 0 to 5.',
      'body': 'Handoff message for baton_create or baton_update.',
      'candidates': 'Candidate list for baton_create or baton_update.',
      'candidates.user_id':
          'Candidate account from tentura_request_participants.',
      'candidates.tier':
          'Priority for automatic selection; lowest number wins.',
      'baton_id':
          'Handoff ID from baton_create or tentura_discussion_read, required '
          'for later baton actions.',
      'can_help': 'Whether I volunteer for this handoff.',
      'partner_user_id':
          'Optional partner account from tentura_request_participants when '
          'volunteering.',
      'inviter_user_id':
          'Account that invited me to partner, from the baton in '
          'tentura_discussion_read.',
      'accept': 'Whether I accept the partner invitation.',
      'user_id':
          'Eligible taker ID from tentura_request_participants for '
          'baton_select; omit for automatic selection.',
      'text': 'Replacement current line for now_line.',
      'base_revision':
          'Current line revision from a prior now_line result or conflict.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_attachment_read': _Help(
    'Download a visible attachment from tentura_discussion_read or '
    'tentura_fact_get. Returns metadata and base64 bytes. For a Request cover '
    'use tentura_request_cover.',
    {
      'attachment_id':
          'Visible attachment ID from tentura_discussion_read or '
          'tentura_fact_get.',
    },
  ),
  // Facts
  'tentura_facts_list': _Help(
    'List visible Facts on a Request, Chat or draft from '
    'tentura_request_search, tentura_post_list or tentura_request_draft. '
    'Returns Fact IDs and details; for personal saves use '
    'tentura_facts_saved.',
    {
      'request_id':
          'Request or Chat ID from tentura_request_search or '
          'tentura_post_list, or the corresponding draft ID.',
    },
  ),
  'tentura_facts_saved': _Help(
    'List personally saved Facts, newest save first. For all visible Facts on '
    'one Request use tentura_facts_list.',
  ),
  'tentura_fact_search': _Help(
    'Search readable Facts across Requests, Chats and drafts. Returns '
    'matches; exclude one ID from tentura_request_search if needed. To search '
    'Request titles use tentura_request_search.',
    {
      'query': 'Text to match against Facts.',
      'exclude_request_id':
          'Optional Request ID from tentura_request_search to leave out.',
    },
  ),
  'tentura_fact_get': _Help(
    'Open one entry from tentura_facts_list using its Fact and container IDs. '
    'Returns text, visibility, revision and attachments. For history use '
    'tentura_fact_revisions.',
    {
      'request_id':
          'Request or Chat ID from tentura_request_search or '
          'tentura_post_list, or the corresponding draft ID.',
    },
  ),
  'tentura_fact_revisions': _Help(
    'Get revision history and events for a Fact from tentura_facts_list as a '
    'Discussion or Chat participant. Newest first; for the latest version use '
    'tentura_fact_get.',
    {
      'request_id':
          'Request or Chat ID from tentura_request_search or '
          'tentura_post_list, or the corresponding draft ID.',
    },
  ),
  'tentura_fact_origin': _Help(
    'Trace a copied Fact from tentura_fact_get. Returns source availability, '
    'visible IDs and change flags. For edits here use tentura_fact_revisions.',
    {
      'request_id':
          'Request or Chat ID from tentura_request_search or '
          'tentura_post_list, or the corresponding draft ID.',
    },
  ),
  'tentura_fact_copy_destinations': _Help(
    'Find writable destinations for a Fact from tentura_facts_list. Returns '
    'choices without copying; use tentura_fact_copy to copy.',
  ),
  'tentura_fact_pin': _Help(
    'Pin a Fact on a Request or Chat from tentura_request_search or '
    'tentura_post_list, optionally citing tentura_discussion_read. Returns '
    'fact_id. For a private bookmark use tentura_fact_save.',
    {
      'text': 'Nonblank Fact text.',
      'request_id':
          'Request or Chat ID from tentura_request_search or '
          'tentura_post_list, or the corresponding draft ID.',
    },
  ),
  'tentura_fact_correct': _Help(
    'Edit a Fact using IDs and revision from tentura_fact_get. Returns Fact '
    'ID and revision. To add an image use tentura_fact_attachment_add.',
    {
      'attachment_ids':
          'Existing attachment IDs from tentura_fact_get to retain in order; '
          'omit to keep them all.',
      'text': 'Nonblank Fact text.',
      'base_revision_seq':
          'Current revisionSeq from tentura_fact_get to guard against stale '
          'edits.',
      'request_id':
          'Request or Chat ID from tentura_request_search or '
          'tentura_post_list, or the corresponding draft ID.',
    },
  ),
  'tentura_fact_attachment_add': _Help(
    'Append an image using IDs and revision from tentura_fact_get. Returns '
    'Fact ID and revision. To change text use tentura_fact_correct.',
    {
      'file': 'Inline image file, recognized by its bytes.',
      'base_revision_seq':
          'Current revisionSeq from tentura_fact_get to guard against stale '
          'edits.',
      'request_id':
          'Request or Chat ID from tentura_request_search or '
          'tentura_post_list, or the corresponding draft ID.',
    },
  ),
  'tentura_fact_restore': _Help(
    'Restore a version from tentura_fact_revisions using IDs and current '
    'revision from tentura_fact_get. Returns Fact ID and new revision. For '
    'fresh text use tentura_fact_correct.',
    {
      'from_seq': 'Historical revision from tentura_fact_revisions.',
      'base_revision_seq':
          'Current revisionSeq from tentura_fact_get to guard against stale '
          'edits.',
      'request_id':
          'Request or Chat ID from tentura_request_search or '
          'tentura_post_list, or the corresponding draft ID.',
    },
  ),
  'tentura_fact_set_visibility': _Help(
    'Change the audience of a Fact from tentura_fact_get and return its ID. '
    'To edit content use tentura_fact_correct.',
    {
      'request_id':
          'Request or Chat ID from tentura_request_search or '
          'tentura_post_list, or the corresponding draft ID.',
    },
  ),
  'tentura_fact_remove': _Help(
    'Permanently remove a Fact from tentura_fact_get and return its ID. To '
    'drop only my bookmark use tentura_fact_unsave.',
    {
      'request_id':
          'Request or Chat ID from tentura_request_search or '
          'tentura_post_list, or the corresponding draft ID.',
    },
  ),
  'tentura_fact_copy': _Help(
    'Copy a Fact from tentura_facts_list into a destination from '
    'tentura_fact_copy_destinations. Returns Fact ID and outcome; '
    'tentura_fact_save saves only a pointer.',
    {
      'request_id':
          'Destination ID from tentura_fact_copy_destinations, not the '
          'source.',
    },
  ),
  'tentura_fact_save': _Help(
    'Bookmark a Fact from tentura_facts_list and return its ID. Use '
    'tentura_fact_copy for a separate copy.',
    {
      'request_id':
          'Request or Chat ID from tentura_request_search or '
          'tentura_post_list, or the corresponding draft ID.',
    },
  ),
  'tentura_fact_unsave': _Help(
    'Drop a bookmark from tentura_facts_saved and return the Fact ID. Unlike '
    'tentura_fact_remove this keeps the original.',
    {
      'fact_id': 'Saved Fact ID from tentura_facts_saved.',
    },
  ),
  // Activity and notifications
  'tentura_activity_offers': _Help(
    'List unanswered Requests forwarded to me and their event details. For '
    'offers to help on my Request use tentura_request_offers.',
  ),
  'tentura_request_activity': _Help(
    'Read events or my notification receipts on a Request from '
    'tentura_my_work. Returns dated items and targets; for Discussion '
    'messages use tentura_discussion_read.',
    {
      'view':
          'log = Request event history (default); receipts = my '
          'notifications, including seen and cleared state.',
    },
  ),
  'tentura_request_people_seen': _Help(
    'Mark the People list seen on a Request I run from tentura_my_work. '
    'Returns seenAt. Use tentura_request_update_seen for updates.',
  ),
  'tentura_request_update_seen': _Help(
    'Mark the latest update seen on a Request from tentura_my_work. Returns '
    'seenAt. Use tentura_discussion_act for Discussion read state.',
  ),
  'tentura_request_update_seen_by': _Help(
    'List readers of the latest update on a Request from tentura_my_work. For '
    'Discussion readers use tentura_discussion_watermarks.',
  ),
  'tentura_attention': _Help(
    'Fetch outstanding tasks and changes since my last acknowledgement. '
    'Returns events, window ID and next_cursor; page through before '
    'tentura_attention_ack. For one Request use tentura_request_activity.',
    {
      'window_id':
          'Previous tentura_attention window_id with its next_cursor; omit '
          'both to start.',
      'cursor':
          'Next_cursor from the same window; omit both for the first page.',
    },
  ),
  'tentura_attention_ack': _Help(
    'Acknowledge a fully fetched tentura_attention window and optionally mark '
    'its receipts seen. Returns window_id. To mark only use '
    'tentura_attention_mark_seen.',
    {
      'window_id': 'Completed window_id from tentura_attention.',
      'receipt_ids':
          'Receipt IDs from tentura_attention to mark seen (default none).',
    },
  ),
  'tentura_attention_mark_seen': _Help(
    'Mark tentura_attention receipts seen without clearing. Returns changed '
    'count; to clear use tentura_attention_clear_snapshot then '
    'tentura_attention_clear.',
    {
      'ids': 'Receipt IDs from tentura_attention.',
    },
  ),
  'tentura_attention_mark_unseen': _Help(
    'Remove the seen mark from tentura_attention receipts. Returns changed '
    'count; to bring back cleared items use tentura_attention_mark_unread.',
    {
      'ids': 'Receipt IDs from tentura_attention.',
    },
  ),
  'tentura_attention_mark_unread': _Help(
    'Return cleared receipts from tentura_request_activity to unread. Returns '
    'changed count. To remove only the seen mark use '
    'tentura_attention_mark_unseen.',
    {
      'ids':
          'Receipt IDs from tentura_request_activity with view receipts, up '
          'to 256 characters each.',
    },
  ),
  'tentura_attention_mark_request_seen': _Help(
    'Mark notifications seen for one Request from tentura_my_work without '
    'clearing. Returns changed count. For individual items use '
    'tentura_attention_mark_seen.',
  ),
  'tentura_attention_mark_all_seen': _Help(
    'Mark notifications seen and clear optional ones. Returns changed count; '
    'for a single Request without clearing use '
    'tentura_attention_mark_request_seen.',
    {
      'surface':
          'myWork = My Work, activity = Activity, fieldPersonLinks = Field '
          'person links; omit for all.',
    },
  ),
  'tentura_attention_settle': _Help(
    'Settle an eligible offer card from tentura_attention without answering. '
    'Returns changed count. To accept an offer use tentura_offer_accept.',
    {
      'kind': 'resolved = handled, dismissed = put away.',
      'receipt_id': 'Receipt ID from tentura_attention.',
    },
  ),
  'tentura_attention_clear_snapshot': _Help(
    'Capture receipts for a Request from tentura_my_work or one receipt from '
    'tentura_attention. Returns token and receipt IDs without clearing. Apply '
    'with tentura_attention_clear.',
    {
      'kind':
          'explicit = deliberate clear (receipt default), request_open = '
          'opening a Request (Request default).',
      'request_id':
          'Request from tentura_my_work; supply this or receipt_id, not both.',
      'receipt_id': 'Receipt from tentura_attention instead of request_id.',
    },
  ),
  'tentura_attention_clear': _Help(
    'Clear only receipts from tentura_attention_clear_snapshot. Returns '
    'operation ID, results and undo details. Use '
    'tentura_attention_dismiss_all for a sweep.',
    {
      'snapshot_token': 'SnapshotToken from tentura_attention_clear_snapshot.',
    },
  ),
  'tentura_attention_dismiss_all': _Help(
    'Dismiss optional Activity notifications and answered cards. Returns '
    'operation ID, progress and undo details. Resume with that ID; use '
    'tentura_attention_clear for a snapshot.',
    {
      'include_outcomes': 'Include outcome cards (default true).',
      'max_batches':
          'Stop after this many batches; omit for no caller-imposed cap.',
      'sweep_id':
          'OperationId from tentura_attention_dismiss_all to continue; omit '
          'to start.',
    },
  ),
  'tentura_attention_undo': _Help(
    'Undo tentura_attention_clear or tentura_attention_dismiss_all within 30 '
    'seconds using its operation ID and token. Returns restored IDs, skips '
    'and failures. For a feedback card use tentura_feedback_prompt_undo.',
    {
      'target_operation_id':
          'Operation ID from tentura_attention_clear or '
          'tentura_attention_dismiss_all, not the new operation_id.',
      'undo_token': 'Matching undoToken from that result.',
    },
  ),
  'tentura_attention_reconcile': _Help(
    'Repair Request obligations and return repair counts and an updated '
    'summary. To inspect without repair use tentura_attention.',
  ),
  'tentura_inbox': _Help(
    'Inspect one forwarded Request from tentura_activity_offers or list by '
    'status. Returns status, forward time and private note. For unanswered '
    'cards use tentura_activity_offers.',
    {
      'request_id':
          'Request from tentura_activity_offers; pass alone instead of status '
          'and pagination.',
      'status':
          'needsMe = unanswered, watching = following, rejected = declined, '
          'closedBeforeResponse = ended first, deletedBeforeResponse = '
          'removed first. Required for a list.',
    },
  ),
  'tentura_inbox_set_status': _Help(
    'Change my private decision on a Request from tentura_inbox. Returns ID, '
    'status and any decision ID. To offer help use tentura_offer_help.',
    {
      'status':
          'needsMe = return to unanswered, watching = follow, rejected = '
          'remove privately.',
      'private_note': 'Optional private reason for rejected only.',
    },
  ),
  'tentura_inbox_not_for_me': _Help(
    'Mark a Request from tentura_inbox or a removal from '
    'tentura_inbox_set_status as not for me. Returns decisionId. To watch use '
    'tentura_inbox_set_status.',
    {
      'request_id': 'Request from tentura_inbox instead of decision_id.',
      'decision_id':
          'Removal decisionId from tentura_inbox_set_status instead of '
          'request_id.',
    },
  ),
  'tentura_inbox_removal_undo': _Help(
    'Reverse one removal from tentura_inbox_not_for_me or '
    'tentura_inbox_set_status and return decisionId. To undo a notification '
    'clear use tentura_attention_undo.',
    {
      'decision_id':
          'DecisionId from tentura_inbox_not_for_me or '
          'tentura_inbox_set_status.',
    },
  ),
  'tentura_inbox_tombstone_dismiss': _Help(
    'Hide an ended or answered Request card from tentura_inbox and return '
    'requestId. For an accepted offer card use '
    'tentura_offer_accepted_dismiss.',
  ),
  'tentura_offer_accepted_dismiss': _Help(
    'Hide my acceptance card for a Request from tentura_my_work and return '
    'requestId. This does not withdraw help like tentura_offer_withdraw.',
  ),
  'tentura_offer_accepted_dismissals': _Help(
    'List Request IDs whose acceptance cards I dismissed. For the offer '
    'itself use tentura_my_help_offer.',
  ),
  'tentura_feedback_prompt': _Help(
    'Get potential review recipients for a Give feedback card from '
    'tentura_attention. Returns collaborators and submission flags. To write '
    'use tentura_statement_submit.',
  ),
  'tentura_feedback_prompt_later': _Help(
    'Hide a Give feedback card from tentura_attention for three days and '
    'return action_id. To dismiss permanently use '
    'tentura_feedback_prompt_dismiss.',
  ),
  'tentura_feedback_prompt_dismiss': _Help(
    'Dismiss a Give feedback card from tentura_attention permanently and '
    'return action_id. To snooze use tentura_feedback_prompt_later.',
  ),
  'tentura_feedback_prompt_undo': _Help(
    'Restore a card from tentura_attention within ten seconds of '
    'tentura_feedback_prompt_later or tentura_feedback_prompt_dismiss. '
    'Returns undone. To read it use tentura_feedback_prompt.',
    {
      'action_id':
          'Action ID from tentura_feedback_prompt_later or '
          'tentura_feedback_prompt_dismiss for this card.',
    },
  ),
  // Profile and preferences
  'tentura_personal_settings': _Help(
    'Read my profile, availability and notification preferences. For somebody '
    'else’s profile use tentura_person_get.',
  ),
  'tentura_profile_update': _Help(
    'Change supplied fields of my profile. Returns performed_count. For a '
    'saved person’s details use tentura_person_update.',
    {
      'display_name': 'Public name, 3 to 32 characters after trimming.',
      'bio': 'Profile description.',
      'handle': 'Account handle; empty to clear.',
      'discoverability': 'Allow others to find me by email.',
    },
  ),
  'tentura_availability_set': _Help(
    'Change my availability and return performed_count. For notification '
    'snoozing use tentura_notification_preferences_set.',
    {
      'action':
          'set_limited = set limited availability, pause = pause until a '
          'date, resume = resume now.',
      'is_limited':
          'True for limited availability; supply only with set_limited.',
    },
  ),
  'tentura_noisy_wall_set': _Help(
    'Toggle automatic quiet for forwards and return performed_count. For '
    'notification schedules use tentura_notification_preferences_set.',
    {
      'enabled': 'True enables automatic quiet; false disables it.',
    },
  ),
  'tentura_notification_preferences_set': _Help(
    'Change supplied notification settings. Returns performed_count. To '
    'update availability instead use tentura_availability_set.',
    {
      'push_categories':
          'Push categories: asksOfMe = asks, unblocksMe = blockers lifted, '
          'coordination = team activity, connections = network, ambient = '
          'background, postsSharedWithMe = shared Chats.',
      'email_categories':
          'Email categories: asksOfMe = asks, unblocksMe = blockers lifted, '
          'coordination = team activity, connections = network, ambient = '
          'background, postsSharedWithMe = shared Chats.',
      'muted_in_app_event_classes':
          'In-app mutes: coordination_churn = coordination changes, '
          'request_progress = Request progress.',
      'quiet_hours_start':
          'First quiet minute in local minutes after midnight.',
      'quiet_hours_end': 'Quiet period end in local minutes after midnight.',
      'clear_quiet_hours':
          'Remove quiet hours instead of setting times (default false).',
      'tz_offset_minutes': 'Local offset from UTC in minutes.',
      'email_digest':
          'off = no digest, daily = once a day, weekly = once a week.',
      'statement_review_digest': 'Enable review digests.',
      'snooze_until': 'Instant to resume notifications, with time zone.',
      'clear_snooze':
          'End snooze instead of setting snooze_until (default false).',
      'lock_screen_safe': 'Use lock-screen-safe notifications.',
      'locale': 'Notification language: en = English, ru = Russian.',
    },
  ),
  // People, trust and contacts
  'tentura_overview': _Help(
    'Check my account profile, counts, effective limits, capacity and open '
    'obligation count. For individual tasks use tentura_attention.',
  ),
  'tentura_guide': _Help(
    'Read Tentura guidance as Markdown before planning a flow. For live '
    'account details use tentura_overview.',
    {
      'topic':
          'overview = basics, trust-and-visibility = access, requests = help '
          'workflow, people-not-on-tentura = saved people, tags-and-field = '
          'organization, etiquette = conduct, assistant-rules = agent policy, '
          'superconnector-playbook = facilitation.',
      'lang': 'Guide language: en = English, ru = Russian.',
    },
  ),
  'tentura_contacts_check': _Help(
    'Check email addresses for discoverable accounts. Returns on_tentura, '
    'not_found or unknown per address, not IDs; use tentura_people_list to '
    'find people by name.',
    {
      'contacts': 'Addresses with caller keys, instead of emails.',
      'contacts.client_key': 'Caller key echoed with this address.',
      'contacts.email': 'Address to check.',
      'emails': 'Plain email addresses instead of keyed contacts.',
    },
  ),
  'tentura_contacts_list': _Help(
    'List my private contact names with subject IDs. To search all saved '
    'people use tentura_people_list.',
  ),
  'tentura_contact_delete': _Help(
    'Remove only my private name for an account from tentura_contacts_list '
    'and return its ID. To change it use tentura_person_update.',
    {
      'person_id': 'Account subjectId from tentura_contacts_list.',
    },
  ),
  'tentura_people_add': _Help(
    'Import people into my Field, optionally with tags from '
    'tentura_tags_list. Returns created, existing, conflicting and refused '
    'rows and limits. For invitation links use tentura_invites_prepare.',
    {
      'dry_run':
          'True previews the import without adding people (default false).',
      'rows': 'People to import together.',
      'rows.client_key': 'Caller key for correlating this row with results.',
      'rows.name': 'Person’s display name.',
      'rows.emails':
          'Contact email addresses, up to 10 of at most 254 characters each.',
      'rows.emoji': 'Optional symbol for this person.',
      'rows.note': 'Private note about the person.',
      'rows.tagIds': 'Private tag IDs from tentura_tags_list.',
    },
  ),
  'tentura_onboarding_resume': _Help(
    'Reconcile a repeatable onboarding run for new people or IDs from '
    'tentura_people_list. Returns revision, item progress, links and draft '
    'state. Use tentura_people_add for import only.',
    {
      'items': 'People in the run; keep item keys stable on retry.',
      'items.item_key': 'Unique caller key within this run.',
      'items.person_id':
          'Existing saved person from tentura_people_list instead of a new '
          'name.',
      'items.name': 'New person’s name instead of person_id.',
      'items.email': 'Optional address for a new person.',
      'items.invite': 'Prepare a personal invitation link (default false).',
      'items.note': 'Nonblank private note.',
      'items.tags': 'Private tag names (default none).',
      'items.external_draft.key': 'Stable caller key for this external draft.',
      'items.external_draft.outcome':
          'created = draft exists, unknown = check before retry, none = no '
          'draft.',
      'post': 'Optional private Chat draft; does not publish.',
      'post.body': 'Nonblank Chat draft text.',
      'arrange': 'Request Field arrangement (default false).',
      'limit': 'Page size for the run.',
      'run_key':
          'Run key: 1–128 ASCII letters, digits or _ . : -. Repeat with the '
          'same item keys in a later session, even after 24 hours, to '
          'reconcile rather than restart.',
      'operation_id': _optionalKey,
    },
  ),
  'tentura_person_update': _Help(
    'Change supplied private details on a card from tentura_people_list and '
    'return person_id. For my public profile use tentura_profile_update.',
    {
      'note': 'Private note on this person.',
      'photo':
          'One private photo, up to 2 MiB; provide base64 or URL, not both.',
      'photo.base64': 'Base64 encoded image bytes.',
      'photo.url': 'Image URL for the server to fetch.',
      'name': 'Name of a saved person not yet on Tentura only.',
      'emoji': 'Symbol for a saved person not yet on Tentura only.',
      'emails': 'Email addresses for a saved person not yet on Tentura only.',
      'contact_name': 'My private name for an existing account only.',
    },
  ),
  'tentura_person_remove': _Help(
    'Permanently remove a saved person not yet on Tentura from '
    'tentura_people_list. Returns ID and notice. Use tentura_field_hide to '
    'hide instead.',
    {
      'person_id': 'Person ID from tentura_people_list with kind phantom.',
    },
  ),
  'tentura_person_note_search': _Help(
    'Search private notes and return matching person IDs. For name search use '
    'tentura_people_list.',
    {
      'query': 'Text to match in my notes.',
    },
  ),
  'tentura_person_note_delete': _Help(
    'Remove my private note on a person from tentura_person_note_search and '
    'return their ID. To replace it use tentura_person_update.',
  ),
  'tentura_person_photo_delete': _Help(
    'Remove my private photo of someone from tentura_people_list and return '
    'their ID. To replace it use tentura_person_update.',
  ),
  'tentura_ties_set': _Help(
    'Suggest a tie involving a saved person from tentura_people_list or '
    'remove one from tentura_person_get. Returns tie ID and notice. For '
    'explicit trust use tentura_connect.',
    {
      'from_id':
          'Start a new tie from my ID from tentura_overview or my saved '
          'person from tentura_people_list.',
      'to_id':
          'Other endpoint from tentura_people_list; at least one endpoint '
          'must have kind phantom.',
      'kind':
          'For creation: know_each_other = acquaintance, from_vouches_to = '
          'start vouches for end, to_vouches_from = reverse.',
      'tie_id':
          'Tie ID from tentura_person_get to remove instead of supplying '
          'endpoints and kind.',
    },
  ),
  'tentura_contexts_list': _Help(
    'List my personal contexts. For groups of people use tentura_tags_list.',
  ),
  'tentura_context_add': _Help(
    'Add a personal context and return the new count. For a people tag use '
    'tentura_person_tag_create.',
    {
      'name': 'New context name.',
    },
  ),
  'tentura_context_delete': _Help(
    'Remove a context from tentura_contexts_list and return the remaining '
    'count. To remove a people tag use tentura_person_tag_delete.',
    {
      'name': 'Existing personal context name.',
    },
  ),
  'tentura_network_statistics': _Help(
    'Get Field account, trust and invitation counts as of now. For individual '
    'joins use tentura_network_changes.',
  ),
  'tentura_network_changes': _Help(
    'List direct registrations over a UTC interval. For all direct invitees '
    'use tentura_invite_genealogy_children.',
    {
      'since': 'Inclusive start timestamp in UTC.',
      'until': 'Exclusive end timestamp in UTC (default now).',
    },
  ),
  'tentura_invite_genealogy': _Help(
    'Trace my invitation chain or paths to a common inviter with an account '
    'from tentura_people_list. Returns links. For direct invitees use '
    'tentura_invite_genealogy_children.',
    {
      'person_id': 'Account from tentura_people_list; omit for my own chain.',
    },
  ),
  'tentura_invite_genealogy_children': _Help(
    'List direct invitees of an account from tentura_people_list with total, '
    'oldest first. For ancestors use tentura_invite_genealogy.',
    {
      'person_id':
          'Account from tentura_people_list; omit for my direct invitees.',
    },
  ),
  'tentura_person_relationships': _Help(
    'Inspect trust directions, mutual friends and trust chain with a person '
    'from tentura_people_list. For their reciprocal connections use '
    'tentura_person_mutual_trust.',
  ),
  'tentura_person_mutual_trust': _Help(
    'List visible accounts sharing mutual trust with a person from '
    'tentura_people_list. For my trust path use tentura_person_relationships.',
  ),
  'tentura_person_explain_reachability': _Help(
    'Check forwarding reachability and evidence for a person from '
    'tentura_people_list. For recipients of a specific Request use '
    'tentura_request_forward_candidates.',
  ),
  'tentura_connect': _Help(
    'Record my explicit trust in an account from tentura_people_list and '
    'return person_id. For a suggested tie use tentura_ties_set.',
  ),
  'tentura_disconnect': _Help(
    'Withdraw my trust in an account from tentura_people_list and return '
    'person_id. To block use tentura_block.',
  ),
  'tentura_block_preview': _Help(
    'Check the impact of blocking an account from tentura_people_list. '
    'Returns cascade and open commitment counts and trust impact. To apply '
    'use tentura_block.',
    {
      'cascade':
          'Include people who joined through this account (default false).',
    },
  ),
  'tentura_block': _Help(
    'Block an account from tentura_people_list and return person_id. Use '
    'tentura_block_preview to check the impact first.',
    {
      'cascade':
          'Also block people who joined through this person (default false). '
          'Check tentura_block_preview first.',
    },
  ),
  'tentura_blocks_list': _Help(
    'List my direct blocks and cascade details. For people affected '
    'indirectly use tentura_block_inherited.',
  ),
  'tentura_block_inherited': _Help(
    'List people blocked through a direct block from tentura_blocks_list. To '
    'keep one blocked independently use tentura_block_promote.',
    {
      'origin_id': 'Directly blocked account ID from tentura_blocks_list.',
    },
  ),
  'tentura_block_promote': _Help(
    'Turn an inherited block from tentura_block_inherited into a direct block '
    'and return person_id. For a new block use tentura_block.',
    {
      'person_id': 'Account ID from tentura_block_inherited.',
    },
  ),
  'tentura_unblock': _Help(
    'Remove my block on an account from tentura_blocks_list and return '
    'person_id. To trust them use tentura_connect.',
    {
      'person_id': 'Directly blocked account from tentura_blocks_list.',
    },
  ),
  // Tags
  'tentura_tags_list': _Help(
    'List my private tags and member IDs. For automatic groups use '
    'tentura_person_auto_tags.',
  ),
  'tentura_tags_apply': _Help(
    'Create or edit private tags from tentura_tags_list and memberships from '
    'tentura_people_list. Returns tag_ids. For membership changes only use '
    'tentura_person_tag_members_apply.',
    {
      'tags': 'Tag edits, each existing ID at most once.',
      'tags.id': 'Existing tag ID from tentura_tags_list; omit to create.',
      'tags.name': 'Tag label, required when creating.',
      'tags.glyph': 'Tag symbol.',
      'tags.color': 'Palette index.',
      'tags.ops': 'Membership changes for this tag (default none).',
      'tags.ops.op': 'add = include person, remove = exclude person.',
      'tags.ops.personId': 'Person from tentura_people_list.',
      'tags.ops.source':
          'Membership source from tentura_person_tag_memberships; default 0 '
          '(manual).',
    },
  ),
  'tentura_person_tags_of': _Help(
    'List my tags on one person from tentura_people_list. To list people in '
    'one tag use tentura_person_tag_memberships.',
  ),
  'tentura_person_tag_memberships': _Help(
    'List members and membership sources for a tag from tentura_tags_list. '
    'For one person’s tags use tentura_person_tags_of.',
  ),
  'tentura_person_tag_create': _Help(
    'Create one private tag, optionally from tentura_person_auto_tags or '
    'tentura_request_search. Returns tag_id. For a batch use '
    'tentura_tags_apply.',
    {
      'name': 'New private label, up to 32 characters.',
      'from_auto_kind':
          'Automatic group code from tentura_person_auto_tags to seed '
          'membership.',
      'from_beacon_id':
          'Request ID from tentura_request_search to seed membership.',
    },
  ),
  'tentura_person_tag_update': _Help(
    'Edit the label, appearance or order of a tag from tentura_tags_list and '
    'return its ID. For membership use tentura_person_tag_members_apply.',
    {
      'name': 'Replacement label, up to 32 characters.',
      'ord': 'New display order.',
    },
  ),
  'tentura_person_tag_delete': _Help(
    'Remove a private tag from tentura_tags_list and its memberships. Returns '
    'ID for tentura_person_tag_restore. For one member use '
    'tentura_person_tag_members_apply.',
  ),
  'tentura_person_tag_restore': _Help(
    'Restore a deleted tag and surviving memberships using the ID from '
    'tentura_person_tag_delete. Returns tag_id. For a new tag use '
    'tentura_person_tag_create.',
    {
      'tag_id': 'Deleted tag ID from tentura_person_tag_delete.',
    },
  ),
  'tentura_person_tag_members_apply': _Help(
    'Edit memberships using tentura_tags_list, tentura_people_list and '
    'tentura_person_tag_memberships. Returns an acknowledgement. Use '
    'tentura_tags_apply to edit tags too.',
    {
      'ops': 'Membership changes with source codes.',
      'ops.op': 'add = include, remove = exclude, keep = retain membership.',
      'ops.tagId': 'Tag ID from tentura_tags_list.',
      'ops.personId': 'Person ID from tentura_people_list.',
      'ops.source':
          'Membership source from tentura_person_tag_memberships; use 0 for '
          'manual changes.',
    },
  ),
  'tentura_person_tag_suggestion_state': _Help(
    'Check whether tag suggestions are enabled and cooling down. To record a '
    'decision use tentura_person_tag_suggestion_record.',
  ),
  'tentura_person_tag_suggestion_record': _Help(
    'Record a tag suggestion decision and acknowledge it. To change '
    'membership use tentura_person_tag_members_apply.',
    {
      'outcome':
          'accepted = took suggestion, skipped = passed, disabled = turn off, '
          'enabled = turn on.',
    },
  ),
  'tentura_person_auto_tags': _Help(
    'List automatic groups with counts and filter preferences. For private '
    'tags use tentura_tags_list.',
  ),
  'tentura_person_auto_tag_members': _Help(
    'List people in a group from tentura_person_auto_tags. For a manual tag '
    'use tentura_person_tag_memberships.',
    {
      'kind':
          '0 = mutual contact, 1 = I trust, 2 = trusts me, 3 = helped me, 4 = '
          'I helped, 5 = worked together, 6 = invited, 7 = forwarded, 8 = new '
          'in Field.',
    },
  ),
  'tentura_person_auto_tag_pref_set': _Help(
    'Set whether a group from tentura_person_auto_tags appears in filters and '
    'acknowledge the change. To edit a private tag use '
    'tentura_person_tag_update.',
    {
      'show_in_filters': 'True shows the group in filters, false hides it.',
      'kind':
          '0 = mutual contact, 1 = I trust, 2 = trusts me, 3 = helped me, 4 = '
          'I helped, 5 = worked together, 6 = invited, 7 = forwarded, 8 = new '
          'in Field.',
    },
  ),
  // Field
  'tentura_field_get': _Help(
    'Read visible Field nodes and pin positions. Use tentura_people_list for '
    'a people directory without layout.',
  ),
  'tentura_field_search': _Help(
    'Find Field people, Requests and Chats by text. Returns matches by '
    'section. For Request status filters use tentura_request_search.',
    {
      'query': 'Nonempty search text.',
      'context': 'Search context (default empty).',
      'limit': 'Results per section (default 20).',
    },
  ),
  'tentura_field_requests': _Help(
    'Refresh selected visible Requests using IDs from tentura_field_get. '
    'Returns current Field entries. For full text use tentura_request_get.',
    {
      'ids': 'Request IDs from tentura_field_get.',
    },
  ),
  'tentura_person_field_items': _Help(
    'List visible Field items for a person from tentura_people_list. For '
    'profile details use tentura_person_get.',
    {
      'bucket': 'active = current, closed = ended, hidden = hidden items.',
      'query': 'Optional search text within this bucket (default empty).',
      'limit': 'Page size; default 20.',
    },
  ),
  'tentura_field_hidden_items': _Help(
    'List items hidden from my Field with IDs for tentura_field_unhide. For '
    'visible items use tentura_field_get.',
  ),
  'tentura_field_hide': _Help(
    'Hide one item from tentura_field_get and return an acknowledgement. '
    'Unlike tentura_person_remove this does not delete a saved person.',
    {
      'target_id': 'Node ID from tentura_field_get matching target_kind.',
      'duration':
          'Requests only: DAY (24 hours), WEEK (7 days) or FOREVER (default).',
    },
  ),
  'tentura_field_unhide': _Help(
    'Show a node from tentura_field_hidden_items again and return an '
    'acknowledgement. To move it use tentura_field_pin.',
    {
      'target_id': 'Hidden node ID from tentura_field_hidden_items.',
    },
  ),
  'tentura_field_acknowledge_new': _Help(
    'Clear new marks for peers from tentura_field_get and return an '
    'acknowledgement. For notifications use tentura_attention_mark_seen.',
    {
      'peer_ids': 'Peer IDs from tentura_field_get.',
    },
  ),
  'tentura_field_anchors': _Help(
    'Read my pinned positions and revision. For all visible nodes use '
    'tentura_field_get.',
  ),
  'tentura_field_anchors_apply': _Help(
    'Position nodes from tentura_field_get. Without operation_id returns '
    'preview token and positions; apply positions or token with operation_id '
    'for snapshot and revision. For grouping use tentura_field_arrange.',
    {
      'positions':
          'Map 1 to 400 node IDs to {xUnits, yUnits} coordinates; omit when '
          'applying a token.',
      'operation_id':
          'Omit for preview. Supply a new retry key to apply; reuse it only '
          'for identical retries.',
    },
  ),
  'tentura_field_anchors_reset': _Help(
    'Clear all Field pins with a history snapshot. Returns revision and '
    'cleared count. Use tentura_field_unpin for selected nodes.',
  ),
  'tentura_field_pin': _Help(
    'Preview pins for nodes from tentura_field_get, then apply the returned '
    'token for snapshot ID and revision. For grouping use '
    'tentura_field_arrange.',
    {
      'ids': 'Distinct node IDs from tentura_field_get for preview only.',
      'positions':
          'Optional map of selected IDs to {xUnits, yUnits} coordinates for '
          'preview.',
      'operation_id':
          'Omit for preview. Supply a new retry key to apply; reuse it only '
          'for identical retries.',
    },
  ),
  'tentura_field_unpin': _Help(
    'Preview releasing pins from tentura_field_anchors, then apply the '
    'returned token for snapshot ID and revision. For all pins use '
    'tentura_field_anchors_reset.',
    {
      'ids': 'Distinct pinned IDs from tentura_field_anchors for preview only.',
      'operation_id':
          'Omit for preview. Supply a new retry key to apply; reuse it only '
          'for identical retries.',
    },
  ),
  'tentura_field_arrange': _Help(
    'Preview groups from tentura_tags_list or tentura_field_get. Returns '
    'positions, summary and token; apply that token for a snapshot ID. For '
    'exact coordinates use tentura_field_anchors_apply.',
    {
      'groups':
          'Preview groups; choose tagId or personIds in each. Omit when '
          'applying.',
      'groups.tagId': 'Tag ID from tentura_tags_list instead of personIds.',
      'groups.personIds': 'Peer IDs from tentura_field_get instead of tagId.',
      'mode': 'by_tags = group by tags, gather = gather selected people.',
      'scope': 'unpinned_only = preserve pins, all = allow pins to move.',
      'operation_id':
          'Omit for preview. Supply a new retry key to apply; reuse it only '
          'for identical retries.',
    },
  ),
  'tentura_field_snapshots': _Help(
    'List favourite and recent saved Field layouts. For current pins use '
    'tentura_field_anchors.',
    {
      'limit': 'Page size; default 20.',
    },
  ),
  'tentura_field_snapshot_save': _Help(
    'Save the current Field layout and return snapshot_id. To apply an older '
    'layout use tentura_field_restore.',
    {
      'kind': '0 = favourite, 1 = history.',
      'reason': '0 = manual, 1 = restore, 2 = reset, 3 = rebuild.',
    },
  ),
  'tentura_field_restore': _Help(
    'Restore a layout from tentura_field_snapshots over later manual moves. '
    'Returns snapshot ID and skips. Use tentura_field_favourite_restore to '
    'also make it favourite.',
  ),
  'tentura_field_favourite_restore': _Help(
    'Restore a layout from tentura_field_snapshots and make it favourite. '
    'Returns snapshot ID and skips. Use tentura_field_restore to restore '
    'only.',
  ),
  'tentura_field_tag_magnets': _Help(
    'List my tag magnet positions. To see pinned nodes use '
    'tentura_field_anchors.',
  ),
  'tentura_field_tag_magnet_upsert': _Help(
    'Set the Field position of a tag from tentura_tags_list and return '
    'tag_id. To move people use tentura_field_pin.',
    {
      'x_units': 'Horizontal position in Field units.',
      'y_units': 'Vertical position in Field units.',
    },
  ),
  'tentura_field_tag_magnet_remove': _Help(
    'Remove a magnet from tentura_field_tag_magnets and return an '
    'acknowledgement. To remove the tag use tentura_person_tag_delete.',
    {
      'tag_id': 'Tag ID from tentura_field_tag_magnets.',
    },
  ),
  // Developer fixtures
  'dev_user_create': _Help(
    'Create or reuse a QA puppet by run_id and key. Returns user_id and both '
    'keys. For existing accounts use dev_users_list.',
    {
      'run_id':
          'Test run label chosen by the caller; use lowercase letters, digits '
          'or ._%+-.',
      'key':
          'Stable puppet key within this run; use lowercase letters, digits '
          'or ._%+-.',
      'display_name': 'Puppet name, 3 to 32 characters after normalization.',
      'invited_by': 'Optional inviter user_id from dev_users_list.',
    },
  ),
  'dev_users_list': _Help(
    'Find QA puppets and their user IDs, run IDs and keys. To create one use '
    'dev_user_create.',
    {
      'run_id': 'Label from dev_user_create; omit for all runs.',
    },
  ),
  'dev_login_link': _Help(
    'Issue a one-time browser URL for a puppet from dev_users_list. To '
    'inspect email use dev_email_latest.',
    {
      'user_id': 'Puppet user_id from dev_users_list.',
    },
  ),
  'dev_user_erase': _Help(
    'Erase a QA account from dev_users_list and return its user_id. To end '
    'only a Chat use dev_post_expire.',
    {
      'user_id': 'Puppet user_id from dev_users_list.',
    },
  ),
  'dev_closure_expire': _Help(
    'Adjust Final check timing for a puppet-authored Request from '
    'tentura_my_work. Returns request_id. For deadline notifications use '
    'dev_request_deadline_advance.',
    {
      'mode':
          'lapse = expire the window (default), early_close = age it for '
          'early closure.',
    },
  ),
  'dev_post_expire': _Help(
    'Expire a puppet-authored Chat from tentura_post_list and return post_id. '
    'For Request closure use dev_closure_expire.',
  ),
  'dev_participant_blocked': _Help(
    'Set a participant from tentura_request_participants on a Request from '
    'tentura_my_work to Blocked for QA. Returns both IDs. For removal use '
    'tentura_member_remove.',
    {
      'user_id': 'Participant userId from tentura_request_participants.',
    },
  ),
  'dev_request_deadline_advance': _Help(
    'Advance a Request from tentura_my_work and return notifications before '
    'and after. To expire Final check use dev_closure_expire.',
    {
      'phase': 'before_due = before the deadline, after_due = past it.',
    },
  ),
  'dev_email_latest': _Help(
    'Inspect the latest QA email for a puppet from dev_users_list. Returns '
    'found and available email details. For notifications use '
    'dev_notifications_rendered.',
  ),
  'dev_notifications_rendered': _Help(
    'Inspect rendered notifications for a puppet from dev_users_list. Returns '
    'notification items. For email use dev_email_latest.',
  ),
};
