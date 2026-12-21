import 'package:tentura_server/utils/id.dart';

import '../port/agent_operation_port.dart';
import '../port/phantom_repository_port.dart';

/// The same owner-locked selection drives both preview and commit. Generated
/// IDs are provisional until commit; a preview never exposes them.
sealed class PersonResolution {
  const PersonResolution();
}

final class NewPerson extends PersonResolution {
  NewPerson() : id = generateId('PH'), onTentura = false;
  const NewPerson.saved(this.id, {this.onTentura = false});
  final String id;

  /// An email of this row matched an account that lets people who have its
  /// email see it is on Tentura. Never identifies the account.
  final bool onTentura;
}

final class ExistingPerson extends PersonResolution {
  const ExistingPerson(this.id);
  final String id;
}

final class ChangedEmail extends PersonResolution {
  const ChangedEmail(this.id);
  final String id;
}

final class SharedAddress extends PersonResolution {
  const SharedAddress();
}

final class CapReached extends PersonResolution {
  const CapReached();
}

typedef SelectedContact = ({String? keyDigest, List<String> emails});
typedef ImportLimits = ({int cap, int remaining, int daily});

final class AgentPeopleImport {
  const AgentPeopleImport(this.rows, this.limits);

  final List<PersonResolution> rows;
  final ImportLimits limits;

  /// Check the entire selection before assigning any address. Names aren't
  /// identifiers. Unkeyed callers retain the first hashed email match.
  static List<PersonResolution> resolve(
    List<SelectedContact> contacts,
    List<ImportedPerson> saved,
    int capacity,
  ) {
    var remaining = capacity;
    final keysByEmail = <String, Set<String>>{};
    for (final contact in contacts) {
      if (contact.keyDigest case final key?) {
        for (final email in contact.emails) {
          (keysByEmail[email] ??= {}).add(key);
        }
      }
    }
    final byKey = <String, ImportedPerson>{};
    final byEmail = <String, Set<String>>{};
    final people = <String, ImportedPerson>{};
    void remember(ImportedPerson person) {
      people[person.id] = person;
      if (person.keyDigest case final key?) byKey[key] = person;
      for (final email in person.emails.whereType<String>()) {
        (byEmail[email] ??= {}).add(person.id);
      }
    }

    saved.forEach(remember);
    final bound = {for (final person in saved) person.id: person.keyDigest};
    PersonResolution resolveOne(SelectedContact contact) {
      final (:keyDigest, :emails) = contact;
      final matches = {
        for (final email in emails) ...?byEmail[email],
      };
      if (keyDigest != null) {
        if (emails.any((email) => (keysByEmail[email]?.length ?? 0) > 1)) {
          return const SharedAddress();
        }
        final prior = byKey[keyDigest];
        if (prior != null && !_sameAddresses(prior, emails)) {
          return ChangedEmail(prior.id);
        }
        if (matches.length > 1 ||
            matches.any((id) => bound[id] != null && bound[id] != keyDigest)) {
          return const SharedAddress();
        }
        if (prior != null) return ExistingPerson(prior.id);
      }
      if (matches.isNotEmpty) {
        final id = matches.reduce((a, b) => a.compareTo(b) < 0 ? a : b);
        if (keyDigest != null) {
          // A key binds only to a person whose saved addresses are exactly
          // its own: a key naming some of them would read as a changed
          // address on the next import.
          if (people[id] case final person?
              when !_sameAddresses(
                person,
                emails,
              )) {
            return const SharedAddress();
          }
          bound[id] = keyDigest;
          byKey[keyDigest] = (
            id: id,
            keyDigest: keyDigest,
            emails: emails.toSet(),
          );
        }
        return ExistingPerson(id);
      }
      if (remaining == 0) return const CapReached();
      remaining--;
      final person = NewPerson();
      bound[person.id] = keyDigest;
      remember((id: person.id, keyDigest: keyDigest, emails: emails.toSet()));
      return person;
    }

    return contacts.map(resolveOne).toList();
  }

  /// A saved address the selection does not name reads as null, so any such
  /// address makes the sets differ.
  static bool _sameAddresses(ImportedPerson person, List<String> emails) =>
      person.emails.length == emails.toSet().length &&
      person.emails.containsAll(emails);

  // Only indexes and counts supplement the usual ordered entity effects.
  // No address, client key, or discovery result belongs in an audit receipt.
  AgentOperationResult get receipt => AgentOperationResult({
    'count': rows.length,
    'changed_email_rows': [
      for (final (i, row) in rows.indexed)
        if (row is ChangedEmail) i,
    ],
    'shared_address_rows': [
      for (final (i, row) in rows.indexed)
        if (row is SharedAddress) i,
    ],
    'cap_reached_rows': [
      for (final (i, row) in rows.indexed)
        if (row is CapReached) i,
    ],
    'active_phantom_cap_count': limits.cap,
    'active_phantom_remaining_count': limits.remaining,
    'contact_check_daily_count': limits.daily,
  });

  List<AgentOperationEffect> get effects => [
    for (final row in rows)
      if (row
          case NewPerson(:final id) ||
              ExistingPerson(:final id) ||
              ChangedEmail(:final id))
        AgentOperationEffect(
          kind: AgentEffectKind.phantom,
          entityId: id,
          outcome: row is NewPerson
              ? AgentEffectOutcome.created
              : AgentEffectOutcome.skipped,
        ),
  ];

  factory AgentPeopleImport.replay(
    AgentOperationResult receipt,
    List<AgentOperationEffect> effects,
    ImportLimits limits,
  ) {
    final fields = receipt.fields;
    Set<int> indices(String field) => switch (fields[field]) {
      final List<Object?> values => values.whereType<int>().toSet(),
      _ => {}, // Legacy receipts only recorded the total count.
    };
    final shared = indices('shared_address_rows');
    final changed = indices('changed_email_rows');
    final refused = indices('cap_reached_rows');
    var next = 0;
    final rows = <PersonResolution>[];
    for (var i = 0; i < effects.length + shared.length + refused.length; i++) {
      if (shared.contains(i)) {
        rows.add(const SharedAddress());
      } else if (refused.contains(i)) {
        rows.add(const CapReached());
      } else {
        final effect = effects[next++];
        if (changed.contains(i)) {
          rows.add(ChangedEmail(effect.entityId));
        } else if (effect.outcome == AgentEffectOutcome.created) {
          rows.add(NewPerson.saved(effect.entityId));
        } else {
          rows.add(ExistingPerson(effect.entityId));
        }
      }
    }
    return AgentPeopleImport(rows, limits);
  }
}
