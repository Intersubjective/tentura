// HTTP client vocabulary, independent of production registration.
const fieldGet = 'tentura_field_get';
const fieldRequests = 'tentura_field_requests';
const fieldItems = 'tentura_person_field_items';
const fieldSearch = 'tentura_field_search';
const fieldHide = 'tentura_field_hide';
const fieldUnhide = 'tentura_field_unhide';
const fieldHidden = 'tentura_field_hidden_items';
const acknowledgeNew = 'tentura_field_acknowledge_new';
const anchors = 'tentura_field_anchors';
const anchorsApply = 'tentura_field_anchors_apply';
const anchorsReset = 'tentura_field_anchors_reset';
const magnets = 'tentura_field_tag_magnets';
const magnetUpsert = 'tentura_field_tag_magnet_upsert';
const magnetRemove = 'tentura_field_tag_magnet_remove';
const snapshotSave = 'tentura_field_snapshot_save';
const snapshots = 'tentura_field_snapshots';
const fieldRestore = 'tentura_field_restore';
const favouriteRestore = 'tentura_field_favourite_restore';
const tagsList = 'tentura_tags_list';
const tagCreate = 'tentura_person_tag_create';
const tagUpdate = 'tentura_person_tag_update';
const tagDelete = 'tentura_person_tag_delete';
const tagRestore = 'tentura_person_tag_restore';
const tagMembersApply = 'tentura_person_tag_members_apply';
const memberships = 'tentura_person_tag_memberships';
const tagsOf = 'tentura_person_tags_of';
const suggestionState = 'tentura_person_tag_suggestion_state';
const suggestionRecord = 'tentura_person_tag_suggestion_record';
const autoTags = 'tentura_person_auto_tags';
const autoMembers = 'tentura_person_auto_tag_members';
const autoPref = 'tentura_person_auto_tag_pref_set';

const fieldActions = {
  'gql.ConstellationAcknowledgeNew': acknowledgeNew,
  'gql.ConstellationAnchorsApply': anchorsApply,
  'gql.ConstellationAnchorsFetch': anchors,
  'gql.ConstellationAnchorsReset': anchorsReset,
  'gql.ConstellationFieldFetch': fieldGet,
  'gql.ConstellationFieldRequestsFetch': fieldRequests,
  'gql.ConstellationLayoutFavouriteRestore': favouriteRestore,
  'gql.ConstellationLayoutSnapshotRestore': fieldRestore,
  'gql.ConstellationLayoutSnapshotSave': snapshotSave,
  'gql.ConstellationLayoutSnapshots': snapshots,
  'gql.ConstellationTagMagnetRemove': magnetRemove,
  'gql.ConstellationTagMagnetUpsert': magnetUpsert,
  'gql.ConstellationTagMagnets': magnets,
  'gql.FieldHiddenItems': fieldHidden,
  'gql.FieldHide': fieldHide,
  'gql.FieldSearch': fieldSearch,
  'gql.FieldUnhide': fieldUnhide,
  'gql.PersonAutoTagMembers': autoMembers,
  'gql.PersonAutoTagPrefSet': autoPref,
  'gql.PersonAutoTags': autoTags,
  'gql.PersonFieldItems': fieldItems,
  'gql.PersonTagCreate': tagCreate,
  'gql.PersonTagDelete': tagDelete,
  'gql.PersonTagMembersApply': tagMembersApply,
  'gql.PersonTagMemberships': memberships,
  'gql.PersonTagRestore': tagRestore,
  'gql.PersonTagSuggestionRecord': suggestionRecord,
  'gql.PersonTagSuggestionState': suggestionState,
  'gql.PersonTagUpdate': tagUpdate,
  'gql.PersonTags': tagsList,
  'gql.PersonTagsOf': tagsOf,
  'screen.ConstellationScreen': fieldGet,
  'screen.PeopleAutoTagScreen': autoTags,
  'screen.PeopleTagScreen': memberships,
  'screen.PeopleTagsScreen': tagsList,
};
