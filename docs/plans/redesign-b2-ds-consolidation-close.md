# DSC-47 — Consolidation close

The [Components by role table](../tentura-design-system.md#components-by-role-look-here-before-writing-a-widget)
records replacements and retirements. DSC-47 itself adds or removes no client
Widget subclasses and changes no UI behavior.

## Post-epic lint ratchet

`client-gates` measured 15 `no_raw_edge_insets`, 7
`no_parallel_design_system_widget`, 6 `no_raw_border_radius`, 10
`no_raw_image_or_avatar_in_features`, and 12 `no_raw_overlay_in_features`
findings. All match `scripts/custom-lint-baseline.txt`; every other custom
rule has zero findings. No baseline increase or refresh is needed for the
per-rule ratchet. `Banner` and `Notice` remain intentionally outside G1.

## G4 widget report

`python3 scripts/new_widgets_report.py cfa177dca46260781b1eaa16f9690b37eac31639`
compares the parent of DSC-1 (theme gate U12) with the DSC-47 starting tree
(`7226cb4f2`). This contiguous lane range includes interleaved fixes. It shows
22 added and 66 removed declarations; unchanged declaration names (including
`ActivityInviteCard`, `PendingAttachmentPreview`, and
`TenturaFullscreenImageViewer`) are covered in the role table, not this delta.

Among the additions below, `TenturaSearchField` and `TenturaTextPromptDialog`
extend `StatefulWidget`; the other 20 extend `StatelessWidget`. The role table
maps each removal to the replacement or marks it as unused. In particular,
`UpdatesFeedDayHeader` uses `TenturaSectionHeader`, `ClosurePersonRow` uses
`TenturaListRow`, `ClosureBookmarkToggle` serves both closure row types,
`OtherProfileAvailabilityLine` uses `TenturaStatusText`, and
`CapabilityGroupSection` replaces both capability group layouts.

```text
Added Widget subclasses:
  packages/client/lib/design_system/components/tentura_avatar_ring.dart:6 TenturaAvatarRing
    Paints a non-interactive ring over an avatar or map node without
    Same-role matches: TenturaAvatarStackRing, TenturaFocusRing
  packages/client/lib/design_system/components/tentura_dismiss_button.dart:7 TenturaDismissButton
    The row dismiss action promoted from the mini-card's close control.
    Same-role matches: OneNodeButton, ShareCodeIconButton, TenturaCommandButton, TenturaInfoHintButton
  packages/client/lib/design_system/components/tentura_list_row.dart:20 TenturaListRow
    A person or other list entry with independently optional content slots.
    Same-role matches: BeaconCardHeaderRow, BeaconHudIconRow, CardTriageActionRow, TenturaAttentionSummaryRow, TenturaEdgeFadedRow, _BadgeRow, _BlockedSegmentRow, _MetadataTableRow
  packages/client/lib/design_system/components/tentura_menu_item_label.dart:8 TenturaMenuItemLabel
    Icon and text for a popup menu item, with an optional destructive tone.
    Same-role matches: TenturaTypeLabel
  packages/client/lib/design_system/components/tentura_notice.dart:17 TenturaNotice
    Inline explanation with optional context and one action.
    Same-role matches: LazyWriteTimeoutNotice
  packages/client/lib/design_system/components/tentura_search_field.dart:19 TenturaSearchField
    The round search control shared by pickers and feeds. This evolves the
  packages/client/lib/design_system/components/tentura_sheet_body.dart:11 TenturaSheetBody
    Lays out the header, scrollable content and footer above the keyboard.
    Same-role matches: BasicChatBody, HudMultilineBody, UnfocusSheetBody
  packages/client/lib/design_system/components/tentura_sheet_header.dart:12 TenturaSheetHeader
    Sheet title with optional supporting text and a leading widget.
    Same-role matches: TenturaSectionHeader
  packages/client/lib/design_system/components/tentura_text_prompt_dialog.dart:19 TenturaTextPromptDialog
    Prompts for text and returns a result only when an action succeeds.
    Same-role matches: QRScanDialog, ShareCodeDialog, ShowSeedDialog, TenturaConfirmDialog
  packages/client/lib/design_system/components/tentura_tone_chip.dart:10 TenturaToneChip
    Read-only, single-line chip for a semantic tone or a plain colored label.
    Same-role matches: AutoTagChip, PersonTagChip, TenturaSetupChip, _SegmentChip
  packages/client/lib/design_system/components/tentura_unread_dot.dart:7 TenturaUnreadDot
    Unread activity marker shared by rows and cards.
    Same-role matches: TenturaPresenceDot
  packages/client/lib/features/beacon_threads/ui/widget/room_attachment_widgets.dart:341 RoomFileAttachmentChips
    Download chips for room files, with a filename that yields to the size.
  packages/client/lib/features/beacon_threads/ui/widget/room_system_line.dart:8 RoomSystemLine
    The centered header of an in-chat system message. [TenturaNotice] uses
    Same-role matches: BeaconCardMetadataLine, BeaconYouResponsibilityLine, FactOriginLine, FactProvenanceLine, RoomMessageEditedDateLine, RoomPlanLine, TenturaStatusLine, TrustToggleLine, _CantMakeLine, _CopiedLine, _FactSystemLine, _RevisedLine, _StatusLine, _TicksLine
  packages/client/lib/features/capability/ui/widget/capability_group_section.dart:16 CapabilityGroupSection
    A capability group with count badges and selectable tags.
  packages/client/lib/features/closure/ui/widget/closure_bookmark_toggle.dart:7 ClosureBookmarkToggle
    Adds a localized toggle state to Material's [IconButton] for closure marks.
    Same-role matches: SupportToggle
  packages/client/lib/features/closure/ui/widget/closure_person_row.dart:9 ClosurePersonRow
    A closure person with a bookmark and optional peer-support controls.
    Same-role matches: BeaconCardHeaderRow, BeaconHudIconRow, CardTriageActionRow, ClosureMemberRow, TenturaAttentionSummaryRow, TenturaEdgeFadedRow, _BadgeRow, _BlockedSegmentRow, _MetadataTableRow
  packages/client/lib/features/constellation/ui/widget/constellation_preview_sheet_frame.dart:9 ConstellationPreviewSheetFrame
    Shared Post and Request preview surface. Unlike [TenturaSheetHeader] or
    Same-role matches: TenturaIdentityTileFrame
  packages/client/lib/features/constellation/ui/widget/field_hidden_items_sheet_frame.dart:7 FieldHiddenItemsSheetFrame
    The Field's hidden-list body and header inside [showTenturaAdaptiveSheet].
    Same-role matches: TenturaIdentityTileFrame
  packages/client/lib/features/constellation/ui/widget/field_hidden_items_sheet_frame.dart:87 HiddenItemRow
    A hidden Field entry with its original top-aligned card and Show target.
    Same-role matches: BeaconCardHeaderRow, BeaconHudIconRow, CardTriageActionRow, ConstellationAppBarRow, ConstellationFieldPreviewAvatarRow, ConstellationTagRow, TenturaAttentionSummaryRow, TenturaEdgeFadedRow, _BadgeRow, _BlockedSegmentRow, _ConstellationFieldListBeaconTitleRow, _MetadataTableRow, _PersonFieldItemRow, _PersonRow
  packages/client/lib/features/updates/ui/widget/updates_feed_day_header.dart:12 UpdatesFeedDayHeader
    Localized calendar-day heading shared by Updates and Activity.
    Same-role matches: TenturaSectionHeader
  packages/client/lib/ui/widget/beacon_parent_link_row.dart:12 BeaconParentLinkRow
    Shared layout for lineage and hierarchy parent references.
    Same-role matches: BeaconCardHeaderRow, BeaconHudIconRow, CardTriageActionRow, TenturaAttentionSummaryRow, TenturaEdgeFadedRow, _BadgeRow, _BlockedSegmentRow, _MetadataTableRow
  packages/client/lib/ui/widget/other_profile_availability_line.dart:11 OtherProfileAvailabilityLine
    Renders another person's availability only when they have a visible status.
    Same-role matches: BeaconCardMetadataLine, BeaconYouResponsibilityLine, TenturaStatusLine, TrustToggleLine
Removed Widget subclasses:
  packages/client/lib/design_system/components/tentura_avatar.dart:520 _SelfHalo
  packages/client/lib/design_system/components/tentura_relation_chip.dart:32 TenturaRelationChip
    Compact, read-only chip naming the viewer's relation to a Request.
    Same-role matches: AutoTagChip, PersonTagChip, TenturaSetupChip, _SegmentChip
  packages/client/lib/features/beacon/ui/dialog/beacon_close_confirm_dialog.dart:6 BeaconCloseConfirmDialog
    Same-role matches: BeaconDeleteDialog, QRScanDialog, ShareCodeDialog, ShowSeedDialog, TenturaConfirmDialog
  packages/client/lib/features/beacon_create/ui/dialog/beacon_publish_dialog.dart:5 BeaconPublishDialog
    Same-role matches: BeaconSendConfirmationDialog, QRScanDialog, ShareCodeDialog, ShowSeedDialog, TenturaConfirmDialog
  packages/client/lib/features/beacon_create/ui/widget/create_details_row.dart:6 CreateDetailsRow
    One row inside the create-form Details card.
    Same-role matches: BeaconCardHeaderRow, BeaconHudIconRow, CardTriageActionRow, TenturaAttentionSummaryRow, TenturaEdgeFadedRow, _BadgeRow, _BlockedSegmentRow, _MetadataTableRow
  packages/client/lib/features/beacon_create/ui/widget/post_bud_invite_step.dart:144 _Notice
    Same-role matches: LazyWriteTimeoutNotice
  packages/client/lib/features/beacon_plan/ui/widget/beacon_plan_surface.dart:600 _PlanEmpty
  packages/client/lib/features/beacon_plan/ui/widget/plan_step_row.dart:193 PlanDayHeader
    Day header of the Plan list (viewer's zone).
    Same-role matches: TenturaSectionHeader, _PlanHeader
  packages/client/lib/features/beacon_threads/ui/widget/beacon_hierarchy_parent_link.dart:43 _UnavailableRow
    Same-role matches: BeaconCardHeaderRow, BeaconHudIconRow, CardTriageActionRow, TenturaAttentionSummaryRow, TenturaEdgeFadedRow, _BadgeRow, _BlockedSegmentRow, _ConflictAttachmentRow, _EmojiSuggestionRow, _FactHistoryTimelineRow, _MentionSuggestionRow, _MetadataTableRow, _PinnedBlockerRow, _ReaderRow, _ThreadDetailTitleMetaRow
  packages/client/lib/features/beacon_threads/ui/widget/beacon_hierarchy_parent_link.dart:79 _AvailableRow
    Same-role matches: BeaconCardHeaderRow, BeaconHudIconRow, CardTriageActionRow, TenturaAttentionSummaryRow, TenturaEdgeFadedRow, _BadgeRow, _BlockedSegmentRow, _ConflictAttachmentRow, _EmojiSuggestionRow, _FactHistoryTimelineRow, _MentionSuggestionRow, _MetadataTableRow, _PinnedBlockerRow, _ReaderRow, _ThreadDetailTitleMetaRow
  packages/client/lib/features/beacon_threads/ui/widget/fact_attachment_preview_strip.dart:67 _ExistingThumb
  packages/client/lib/features/beacon_threads/ui/widget/fact_attachment_preview_strip.dart:115 _PendingThumb
  packages/client/lib/features/beacon_threads/ui/widget/fact_attachment_preview_strip.dart:177 _RemovableThumb
  packages/client/lib/features/beacon_threads/ui/widget/fact_history_sheet.dart:230 _HistoryUndoBanner
    Same-role matches: _ComposerQuotedFactBanner, _ComposerReplyBanner
  packages/client/lib/features/beacon_threads/ui/widget/room_attachment_widgets.dart:318 RoomAttachmentFullscreenGallery
    Full-screen swipe gallery for room message image attachments.
    Same-role matches: BeaconImageGallery
  packages/client/lib/features/beacon_threads/ui/widget/room_message_tile.dart:3094 _ReactorAvatarStrip
    Same-role matches: BeaconCompactMetadataStrip, FactAttachmentPreviewStrip
  packages/client/lib/features/beacon_threads/ui/widget/room_message_tile.dart:3858 _CenteredSystemNotice
    One-line centered system notice (Post turned into a Request, a status
    Same-role matches: BeaconHierarchyNotice, LazyWriteTimeoutNotice, _CenteredLinkNotice, _ChildCreatedCenteredNotice
  packages/client/lib/features/beacon_threads/ui/widget/thread_detail.dart:103 ThreadDetailColumnChrome
    Compact header for a nested thread inside the ops|room split column.
  packages/client/lib/features/beacon_view/ui/widget/beacon_child_requests_section.dart:301 _GroupErrorRow
    Same-role matches: BeaconCardHeaderRow, BeaconDetailsFactsAccessRow, BeaconHudIconRow, CardTriageActionRow, HelpPathChainRow, TenturaAttentionSummaryRow, TenturaEdgeFadedRow, UnifiedForwardRow, _AuthorSeenRow, _BadgeRow, _BlockedSegmentRow, _FactCardFileRow, _FactRow, _InviteRow, _MetadataTableRow, _PlaceholderForwardRow
  packages/client/lib/features/beacon_view/ui/widget/beacon_my_invite_banner.dart:53 _Banner
    Same-role matches: BeaconMyInviteBanner, ClosedRequestBanner, RequestAccessReasonBanner, _ComposerQuotedFactBanner, _ComposerReplyBanner
  packages/client/lib/features/beacon_view/ui/widget/beacon_operational_header_card.dart:333 BeaconCardPillReadOnly
    Read-only lifecycle pill (legacy beacon detail strip).
  packages/client/lib/features/beacon_view/ui/widget/unified_forward_row.dart:391 _AvatarRinged
  packages/client/lib/features/block/ui/sheet/block_user_sheet.dart:223 _WithdrawalNotice
    Same-role matches: LazyWriteTimeoutNotice
  packages/client/lib/features/capability/ui/screen/routing_mute_screen.dart:120 _GroupSection
  packages/client/lib/features/capability/ui/widget/capability_chip_set.dart:152 _GroupSection
  packages/client/lib/features/capability/ui/widget/capability_search_field.dart:8 CapabilitySearchField
    Search box above a long `CapabilityChipSet`; pass its text as the set's
  packages/client/lib/features/capability/ui/widget/removable_capability_chips.dart:11 RemovableCapabilityChips
    Removable capability chips for editable requirement selections.
    Same-role matches: ForwardCapabilityChips
  packages/client/lib/features/closure/ui/screen/closure_helper_screen.dart:310 _PersonRow
    One person: name, optional ▲/▼ marker, optional support toggle, bookmark.
    Same-role matches: BeaconCardHeaderRow, BeaconHudIconRow, CardTriageActionRow, ClosureMemberRow, TenturaAttentionSummaryRow, TenturaEdgeFadedRow, _BadgeRow, _BlockedSegmentRow, _MetadataTableRow
  packages/client/lib/features/closure/ui/widget/closure_result_card.dart:181 _MarkRow
    Same-role matches: BeaconCardHeaderRow, BeaconHudIconRow, CardTriageActionRow, ClosureMemberRow, TenturaAttentionSummaryRow, TenturaEdgeFadedRow, _BadgeRow, _BlockedSegmentRow, _MetadataTableRow
  packages/client/lib/features/constellation/ui/widget/constellation_request_label.dart:156 ConstellationRequestLabel
    Same-role matches: TenturaTypeLabel
  packages/client/lib/features/constellation/ui/widget/constellation_text_view.dart:662 _ConstellationFieldListUnreadDot
    Trailing unread marker for Field list beacon rows (#256 xdle.5, #258).
    Same-role matches: TenturaPresenceDot, _OverviewDot
  packages/client/lib/features/context/ui/dialog/context_add_dialog.dart:9 ContextAddDialog
    Same-role matches: QRScanDialog, ShareCodeDialog, ShowSeedDialog, TenturaConfirmDialog
  packages/client/lib/features/context/ui/dialog/context_remove_dialog.dart:5 ContextRemoveDialog
    Same-role matches: QRScanDialog, ShareCodeDialog, ShowSeedDialog, TenturaConfirmDialog
  packages/client/lib/features/forward/ui/screen/person_forward_screen.dart:198 _UnreachableBanner
    Same-role matches: _ComposerQuotedFactBanner, _ComposerReplyBanner
  packages/client/lib/features/forward/ui/screen/person_forward_screen.dart:232 _AvailabilityPausedBanner
    Same-role matches: _ComposerQuotedFactBanner, _ComposerReplyBanner
  packages/client/lib/features/forward/ui/widget/forward_recipient_row.dart:803 _CapabilityHintChip
    Same-role matches: AutoTagChip, PersonTagChip, TenturaSetupChip, _SegmentChip
  packages/client/lib/features/forward/ui/widget/forward_recipient_row.dart:943 _LineageMemoryBadge
    Same-role matches: ProfileAuthorStarBadge, TenturaCountBadge
  packages/client/lib/features/forward/ui/widget/lineage_forward_section.dart:8 LineageForwardSectionHeader
    Same-role matches: TenturaSectionHeader
  packages/client/lib/features/friends/ui/dialog/friend_remove_dialog.dart:10 FriendRemoveDialog
    Same-role matches: QRScanDialog, ShareCodeDialog, ShowSeedDialog, TenturaConfirmDialog
  packages/client/lib/features/friends/ui/screen/friends_screen.dart:944 _AcceptedEmptyState
    Same-role matches: TenturaEmptyState
  packages/client/lib/features/friends/ui/widget/pending_invites_empty_state.dart:10 PendingInvitesEmptyState
    Empty state for the Pending invitations list.
    Same-role matches: TenturaEmptyState
  packages/client/lib/features/graph/ui/widget/graph_node_widget.dart:361 _FocusRing
    Selection ring for the node that owns [GraphState.focus] / the action panel.
    Same-role matches: TenturaAvatarStackRing, TenturaFocusRing
  packages/client/lib/features/graph/ui/widget/graph_node_widget.dart:435 _OriginRing
    Distinct primary ring for the graph origin (ego / genealogy viewer).
    Same-role matches: TenturaAvatarStackRing, TenturaFocusRing
  packages/client/lib/features/graph/ui/widget/graph_node_widget.dart:488 _HelpOffererRing
    Distinct accent ring for users who offered help for the focused beacon
    Same-role matches: TenturaAvatarStackRing, TenturaFocusRing
  packages/client/lib/features/graph/ui/widget/graph_person_context_panel.dart:405 _OtherProfileAvailabilityLine
    Same-role matches: BeaconCardMetadataLine, BeaconYouResponsibilityLine, TenturaStatusLine, TrustToggleLine
  packages/client/lib/features/home/ui/widget/how_tentura_works_content.dart:147 _OrientNavRow
    Same-role matches: BeaconCardHeaderRow, BeaconHudIconRow, CardTriageActionRow, TenturaAttentionSummaryRow, TenturaEdgeFadedRow, _BadgeRow, _BlockedSegmentRow, _MetadataTableRow
  packages/client/lib/features/inbox/ui/widget/activity_watching_digest_row.dart:12 ActivityWatchingDigestRow
    Aggregate watching-updates row (design §5.3).
    Same-role matches: BeaconCardHeaderRow, BeaconHudIconRow, CardTriageActionRow, InboxWatchlistRow, PostAttentionRow, PostConversationRow, TenturaAttentionSummaryRow, TenturaEdgeFadedRow, TombstoneRow, _BadgeRow, _BlockedSegmentRow, _MetadataTableRow
  packages/client/lib/features/inbox/ui/widget/attention_mini_card.dart:628 _DismissControl
    Same-role matches: TenturaTopBarControl
  packages/client/lib/features/inbox/ui/widget/rejection_dialog.dart:19 _InboxNoteDialog
    Same-role matches: QRScanDialog, ShareCodeDialog, ShowSeedDialog, TenturaConfirmDialog
  packages/client/lib/features/inbox/ui/widget/tombstone_row.dart:294 _DismissControl
    Same-role matches: TenturaTopBarControl
  packages/client/lib/features/invitation/ui/dialog/invitation_addressee_dialog.dart:12 InvitationAddresseeDialog
    Asks "for whom is this invite?" (required) — the name is the issuer's
    Same-role matches: InvitationAcceptDialog, QRScanDialog, ShareCodeDialog, ShowSeedDialog, TenturaConfirmDialog
  packages/client/lib/features/invitation/ui/dialog/invitation_remove_dialog.dart:8 InvitationRemoveDialog
    Confirms removing a pending invite: `true` removes it; Keep invite (or
    Same-role matches: InvitationAcceptDialog, QRScanDialog, ShareCodeDialog, ShowSeedDialog, TenturaConfirmDialog
  packages/client/lib/features/my_work/ui/widget/compact_forwarder_avatars.dart:8 CompactForwarderAvatars
    Tiny overlapping forwarder avatars + optional `+N` (inbox / My Work surfaces).
    Same-role matches: OverlappingPeopleAvatars
  packages/client/lib/features/notification_settings/ui/screen/notification_settings_screen.dart:198 _SectionHeader
    Same-role matches: TenturaSectionHeader
  packages/client/lib/features/post_view/ui/screen/post_view_screen.dart:830 _MenuRow
    Same-role matches: BeaconCardHeaderRow, BeaconHudIconRow, CardTriageActionRow, TenturaAttentionSummaryRow, TenturaEdgeFadedRow, _BadgeRow, _BlockedSegmentRow, _MetadataTableRow, _PersonRow
  packages/client/lib/features/profile/ui/dialog/my_profile_delete.dart:8 MyProfileDeleteDialog
    Same-role matches: QRScanDialog, ShareCodeDialog, ShowSeedDialog, TenturaConfirmDialog
  packages/client/lib/features/profile_view/ui/dialog/rename_contact_dialog.dart:20 RenameContactDialog
    Subjective profiles: rename [profile] as the viewer sees them.
    Same-role matches: EditCapabilitiesDialog, QRScanDialog, ShareCodeDialog, ShowSeedDialog, TenturaConfirmDialog
  packages/client/lib/features/profile_view/ui/widget/profile_shared_beacons_sliver.dart:82 _SectionHeader
    Same-role matches: TenturaSectionHeader
  packages/client/lib/features/profile_view/ui/widget/profile_view_body.dart:161 _OtherProfileAvailabilityLine
    Same-role matches: BeaconCardMetadataLine, BeaconYouResponsibilityLine, TenturaStatusLine, TrustToggleLine, _ProfileTrustRelationLine
  packages/client/lib/features/updates/ui/widget/updates_feed_search_field.dart:6 UpdatesFeedSearchField
  packages/client/lib/features/updates/ui/widget/updates_feed_tile.dart:683 _ActivityDismissControl
    #476: the same × the Activity tombstones and cards wear (48 dp target).
    Same-role matches: TenturaTopBarControl
  packages/client/lib/ui/widget/basic_chat_body.dart:1954 _ComposerUnsentNotice
    «Not sent — you're offline» (#513) or, after a timeout, «Not confirmed»
    Same-role matches: LazyWriteTimeoutNotice
  packages/client/lib/ui/widget/beacon_card_primitives.dart:677 BeaconCardCategoryMeta
    Topic / category line (icon + label) for beacon card headers.
    Same-role matches: _LocationMeta, _ScheduleMeta
  packages/client/lib/ui/widget/beacon_request_preview_identity.dart:439 _PreviewFacePile
    Same-role matches: BeaconInvolvedPeopleFacePile
  packages/client/lib/ui/widget/realtime_status_presenter.dart:88 _RealtimeOfflineBanner
    Same-role matches: _ComposerQuotedFactBanner, _ComposerReplyBanner
  packages/client/lib/ui/widget/realtime_status_presenter.dart:134 _RealtimeBackOnlineBanner
    Same-role matches: _ComposerQuotedFactBanner, _ComposerReplyBanner
```
