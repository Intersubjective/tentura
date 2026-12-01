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
