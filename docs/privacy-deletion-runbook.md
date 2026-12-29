# Deletion requests from people outside Tentura

People without an account can email [privacy@tentura.io](mailto:privacy@tentura.io) to ask us to remove their information.

1. Verify that the requester controls the email address to look up. If the
   entry has no email, verify the person's identity and confirm the exact
   display name and the account ID of the person who added the entry before
   using the name lookup. Ask for clarification if there is any ambiguity.
2. On the admin host, use the deployed server's PostgreSQL settings and
   complete `CONTACT_MATCH_HMAC_KEYS` key ring. Set `POSTGRES_DBNAME` explicitly.
   From `packages/server`, run the email lookup across all owners, or use the
   name lookup for the confirmed owner only.

   ```sh
   dart run bin/utils/delete_phantom.dart --email 'alice@example.com'
   dart run bin/utils/delete_phantom.dart --owner U0123456789ab --name 'Alice Smith'
   ```

3. Save the command's erasure lines in the restricted operator log. Each line
   gives the deleted entry ID, owner ID and lookup method. Keep the requester's
   email out of that log. The command leaves registered accounts, entries
   linked to an account and entries with claimed invitations in place. If no
   eligible entry was found, confirm the lookup details before closing the
   request. If the command fails partway through, keep any erasure lines
   already printed and rerun after resolving the error.
4. Tell the requester the outcome without revealing who added an entry or
   sharing internal IDs. After successful removal, you can reply:

   > We removed the matching entries that contained your information.

## Registered account erasure

1. Verify the requester's identity and confirm the exact Tentura account ID.
   Before erasure, note any identifiers needed for the vendor cleanup below in
   the restricted case record. Do not copy tokens or email addresses into command
   output or general logs.
2. On the admin host, load the deployed server's PostgreSQL settings and set
   `POSTGRES_DBNAME` explicitly. From `packages/server`, preview the confirmed
   account, then run erasure only after checking the ID and database:

   ```sh
   dart run bin/utils/erase_user.dart --user USER_ID --dry-run
   dart run bin/utils/erase_user.dart --user USER_ID
   ```

   Replace `USER_ID` with the confirmed ID. The preview counts owned Requests
   and Posts (`owned_beacons`), child commands, authored room attachments and
   owned images without changing rows or storage. The execution uses the same
   erasure as `userDelete` and queues object deletion durably. Keep the task
   worker running with the correct object-storage configuration; check for
   pending or failed image and private object cleanup before marking the
   request complete. Media still referenced by surviving content is retained
   by the existing cleanup rules.

   Account erasure deletes statements written by or about the account and their
   return notes. Restricted moderation copies of reported text remain for up
   to 90 days from the report, even after the underlying text or account is erased.
3. Record the result in the restricted operator log. If execution fails, resolve
   the error and rerun for the same ID. `No matching account eligible for erasure.`
   means the account is already absent or the ID or database is wrong; verify
   which before closing the request. An absent account does not confirm that
   storage or vendor cleanup has finished.
4. Complete and record this manual vendor checklist:
   - **Sentry**: Search the relevant projects for events or replays linked to the
     account ID. Use the available deletion or redaction controls, or request
     removal through vendor support. Record any residual retention.
   - **Resend**: Look up the verified address in contacts and remove matching
     entries. Review retained email activity for the address and request removal
     through vendor support where it is not available in the dashboard.
   - **FCM** (Firebase Cloud Messaging): Verify the account's registration rows
     are gone, remove any account-specific topic subscriptions, and have reachable
     installations delete their old registration tokens. Check vendor retention
     for any remaining delivery records.
