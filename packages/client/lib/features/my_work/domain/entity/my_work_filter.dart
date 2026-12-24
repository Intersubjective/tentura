enum MyWorkFilter {
  active,
  authored,
  helpOffered,
  drafts,
  all,
  archived,
}

/// Primary filters on the Requests desk, in reading order.
const kMyWorkPrimaryFilters = [
  MyWorkFilter.active,
  MyWorkFilter.helpOffered,
  MyWorkFilter.drafts,
  MyWorkFilter.archived,
];
