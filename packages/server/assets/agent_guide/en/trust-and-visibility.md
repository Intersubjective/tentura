# Trust and visibility

Connections express who you know. Visibility between people is mutual where Tentura makes them visible to each other. Reach depends on the network and can change as connections change. Use the people the app shows as eligible for a particular action.

Forwarding lets someone see the Request and decide whether to offer help. Admission to the discussion is a separate decision. Connect only to a person the user has chosen and can already see. An email match alone never authorizes a connection.

## Help tags

In `tentura_person_get`, `help_tags` gives your personal view of how someone can help, not a public rating. Each tag’s `tier` and `explanation` tell you where it came from. Results come before forwarding choices:

- `ownOutcome` (`own_experience`): You confirmed this person’s help on a Request.
- `networkOutcome` (`network_results`): Someone in your network confirmed this person’s help on a Request.
- `ownRouting` (`you_forwarded`): You forwarded a Request to this person for this kind of help.
- `networkSeed` (`network_picked`): Someone in your network picked this person for this kind of help.

Use `tentura_person_tag_evidence` with `person_id` and `tag` to see who confirmed the help, forwarded a Request or picked the person, when, and on which Request. Your access determines what you see: a hidden person appears as “someone in your network” and a hidden Request as “a Request you cannot see”. Pass `nextCursor` as `cursor` for the next page, until `nextCursor` is null.
