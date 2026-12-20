# Trust and visibility

Connections express who you know. Visibility between people is mutual where Tentura makes them visible to each other. Reach depends on the network and can change as connections change. Use the people the app shows as eligible for a particular action.

Forwarding lets someone see the Request and decide whether to offer help. Admission to the discussion is a separate decision. Connect only to a person the user has chosen and can already see. An email match alone never authorizes a connection.

## Check reach and shared work

Use `tentura_person_explain_reachability` with `person_id` to check whether a person is reachable for forwarding. `reasons` can show mutual visibility, shared active Requests and up to 20 visible mutual connections. `n` counts only the IDs shown. This is not permission to forward a particular Request or evidence of trust.

Use `tentura_people_context` with `person_ids` (1–100 IDs) for the viewer’s vote (`myVote`), personal `help_tags`, and up to 20 shared active Requests (`sharedRequests` with titles, `sharedContexts` with IDs). Results follow the first occurrence of each ID. A `status` of `unavailable` or a `person_unavailable` refusal does not establish whether the person exists or why they cannot be seen.

## Help tags

In `tentura_person_get`, `help_tags` gives your personal view of how someone can help, not a public rating. Each tag’s `tier` and `explanation` tell you where it came from. Results come before forwarding choices:

- `ownOutcome` (`own_experience`): You confirmed this person’s help on a Request.
- `networkOutcome` (`network_results`): Someone in your network confirmed this person’s help on a Request.
- `ownRouting` (`you_forwarded`): You forwarded a Request to this person for this kind of help.
- `networkSeed` (`network_picked`): Someone in your network picked this person for this kind of help.

Use `tentura_person_tag_evidence` with `person_id` and `tag` to see who confirmed the help, forwarded a Request or picked the person, when, and on which Request. Your access determines what you see: a hidden person appears as “someone in your network” and a hidden Request as “a Request you cannot see”. Pass `nextCursor` as `cursor` for the next page, until `nextCursor` is null.
