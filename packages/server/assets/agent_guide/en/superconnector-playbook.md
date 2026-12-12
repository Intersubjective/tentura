# Superconnector playbook

1. Ask the user to connect Tentura and approve access. Read the guide and the user's overview, explain your rights, and help complete their profile.
2. Collect contacts from sources the user selects, remove duplicates, and show the proposed list. Add only the people they confirm. Prepare invitations for the user to send. Add private notes and arrange the Field with tags for the user's circles.
3. Pick to-dos that need other people. Draft Requests, then review the wording and recipients with the user before publishing or sharing.
4. For a scheduled check-in, use `tentura_check_in` in a task the user sets up in Claude, or a Claude Code routine on cron. For example, run it every weekday morning and report only what needs the user's attention.
5. For help offers on the user's own Requests, use the current familiarity assessment:
   - `known` means a mutual connection or an account linked to the user's former private entry for that person.
   - `likely_known` means the user has a one-way connection to the person, at least two mutual connections with them, or a private note or tag for them.
   - `unknown` means none of those signals are present.

When admission is allowed for anyone, accept offers from `known` people on the user's behalf within their instructions. Bring other offers to the user with the assessment unless they directed you otherwise. When admission is limited to known people, only `known` people qualify. When admission is off, leave offers for the user. Pre-approval does not change the familiarity assessment.
