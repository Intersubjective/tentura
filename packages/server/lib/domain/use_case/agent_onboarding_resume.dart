import 'dart:convert';
import 'dart:math' show max;

import 'package:clock/clock.dart';
import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_server/consts/people_tag_consts.dart';

import '../entity/agent_auth.dart';
import '../entity/beacon_kind.dart';
import '../entity/onboarding_run.dart';
import '../entity/person_subject.dart';
import '../entity/person_tag.dart';
import '../exception.dart';
import '../exception_codes.dart';
import '../port/agent_budget_port.dart';
import '../port/agent_operation_port.dart';
import '../port/mutating_unit_of_work_port.dart';
import '../port/onboarding_run_repository_port.dart';
import '../port/owner_graph_transaction_port.dart';
import '../util/agent_operation_digest.dart';
import 'beacon_case.dart';
import 'contact_check_case.dart';
import 'field_arrange_case.dart';
import 'people_tags_case.dart';
import 'person_note_case.dart';
import 'phantom_case.dart';
import 'post_case.dart';

/// The operation a resume writes under, the first chunk index a crashed
/// earlier call of it did not commit, and the hook a test harness uses to
/// interrupt it after a step has committed.
typedef OnboardingCall = ({
  AgentPrincipal principal,
  AgentOperationKey operation,
  int fence,
  int firstChunk,
  Future<void> Function(OnboardingStep step) afterStep,
});

/// Reconciles an onboarding plan with the owner's current, authorized state
/// and takes only the steps still missing. Each step of each item commits
/// with its operation effects, so a crash at any point resumes from the next
/// step without repeating one. What the owner changed since is reported and
/// kept, never redone.
final class AgentOnboardingResume {
  const AgentOnboardingResume({
    required this._ownerGraph,
    required this._work,
    required this._runs,
    required this._people,
    required this._checks,
    required this._tags,
    required this._notes,
    required this._beacons,
    required this._posts,
    required this._field,
    required this._budget,
    required this._operations,
  });

  static const lease = Duration(seconds: 60);
  static const _uuid = Uuid();

  final OwnerGraphTransactionPort _ownerGraph;
  final MutatingUnitOfWorkPort _work;
  final OnboardingRunRepositoryPort _runs;
  final PhantomCase _people;
  final ContactCheckCase _checks;
  final PeopleTagsCase _tags;
  final PersonNoteCase _notes;
  final BeaconCase _beacons;
  final PostCase _posts;
  final FieldArrangeCase _field;
  final AgentBudgetPort _budget;
  final AgentOperationPort _operations;

  /// Rebuild the full response from the checkpoint and the owner's current
  /// view. The operation audit deliberately contains neither links nor notes.
  Future<OnboardingReport> replay(OnboardingPlan plan, String owner) async {
    final run = _Progress(plan, owner, _digester(owner));
    final snapshot = await _runs.readSnapshot(
      owner,
      run.digest,
      run.itemDigests,
    );
    run.restore(snapshot);
    return _reportPage(run, await _reports(run), (
      revision: snapshot.revision,
      changedRevisions: {
        for (final item in run.items) item.digest: item.record.changedRevision,
      },
    ));
  }

  Future<OnboardingReport> resume(OnboardingPlan plan, OnboardingCall call) {
    final owner = call.principal.userId;
    final run = _Run(plan, call, _digester(owner));
    return _owned(owner, (scope) async {
      return _runs.claim(
        scope,
        ownerId: owner,
        runDigest: run.digest,
        itemDigests: run.itemDigests,
        now: clock.now(),
        lease: lease,
      );
    }).then((claim) async {
      switch (claim) {
        case OnboardingRunBusy(:final revision, :final retryAfterSeconds):
          return _busy(run, revision, retryAfterSeconds);
        case final OnboardingRunClaimed claimed:
          try {
            return await _resume(run, claimed);
          } on Object {
            await _owned(
              owner,
              (scope) => _runs.release(
                scope,
                ownerId: owner,
                runDigest: run.digest,
                fence: claimed.fence,
              ),
            );
            rethrow;
          }
      }
    });
  }

  OnboardingReport _busy(_Run run, int revision, int retryAfterSeconds) {
    final busy = (
      code: OnboardingCode.operationInProgress,
      retryAfterSeconds: retryAfterSeconds,
    );
    final page = _page(run.plan, run.items);
    return OnboardingReport(
      revision: revision,
      nextOffset: page.next,
      items: [
        for (final item in page.items)
          OnboardingItemReport(
            itemKey: item.plan.itemKey,
            status: OnboardingStatus.pending,
            refusal: busy,
          ),
      ],
      post: run.plan.postBody == null
          ? null
          : OnboardingPostReport(status: 'pending', refusal: busy),
    );
  }

  Future<OnboardingReport> _resume(_Run run, OnboardingRunClaimed claim) async {
    final owner = run.owner;
    run
      ..fence = claim.fence
      ..restore(claim.snapshot);

    // Who the plan names, as the owner may currently see them.
    final before = await _runs.readOwnerView(owner, run.personIds);
    final adopted = <(_Item, String)>[];
    for (final item in run.items) {
      switch (item.plan.target) {
        case OnboardingKnownPerson(:final id):
          if (!_available(before, id, owner)) {
            item.unavailable = true;
          } else if (item.record.personId != id) {
            adopted.add((item, id));
          }
        case OnboardingNewPerson():
          if (item.record.personId case final id?
              when !before.phantoms.containsKey(id)) {
            item.unavailable = true; // The owner deleted the person.
          }
      }
      if (item.record.personId case final id? when !item.unavailable) {
        item
          ..merged = before.phantoms[id]?.merged ?? false
          ..joining = before.phantoms[id]?.joining ?? false;
      }
    }
    if (adopted.isNotEmpty) {
      await _fenced(run, (scope) async {
        for (final (item, id) in adopted) {
          await _runs.recordItem(
            scope,
            ownerId: owner,
            runDigest: run.digest,
            itemDigest: item.digest,
            personId: id,
          );
          item.update(personId: id);
        }
      });
    }

    await _step(run, OnboardingStep.person, _createPeople);
    await _step(run, OnboardingStep.invite, _invite);
    await _step(run, OnboardingStep.tags, _applyTags);
    await _step(run, OnboardingStep.note, _writeNotes);
    await _step(run, OnboardingStep.post, _draftPost);
    await _step(run, OnboardingStep.arrange, _arrange);

    final reports = await _reports(run);
    final settled = await _fenced(
      run,
      (scope) => _runs.settle(
        scope,
        ownerId: owner,
        runDigest: run.digest,
        reportDigests: {
          for (final MapEntry(:key, :value) in reports.entries)
            key: _reportDigest(run, value),
        },
      ),
    );
    return _reportPage(run, reports, settled);
  }

  Future<Map<String, OnboardingItemReport>> _reports(_Progress run) async {
    final view = await _runs.readOwnerView(run.owner, run.personIds);
    return {
      for (final item in run.items) item.digest: _report(run, item, view),
    };
  }

  Future<OnboardingReport> _reportPage(
    _Progress run,
    Map<String, OnboardingItemReport> reports,
    OnboardingSettled settled,
  ) async {
    final since = run.plan.since;
    final changed = [
      for (final item in run.items)
        if (since == null ||
            (settled.changedRevisions[item.digest] ?? 0) > since)
          item,
    ];
    final page = _page(run.plan, changed);
    return OnboardingReport(
      revision: settled.revision,
      unchanged: run.items.length - changed.length,
      nextOffset: page.next,
      items: [for (final item in page.items) reports[item.digest]!],
      post: await _postReport(run),
    );
  }

  static ({List<_Item> items, int? next}) _page(
    OnboardingPlan plan,
    List<_Item> items,
  ) {
    final end = plan.offset + plan.limit;
    return (
      items: items.skip(plan.offset).take(plan.limit).toList(),
      next: end < items.length ? end : null,
    );
  }

  /// Runs one step for every item that still needs it and, once any of them
  /// has committed, hands control to the harness hook.
  Future<void> _step(
    _Run run,
    OnboardingStep step,
    Future<bool> Function(_Run run) perform,
  ) async {
    if (await perform(run)) await run.call.afterStep(step);
  }

  /// Runs one write of the run while this call still holds its lease, and
  /// extends the lease in the same transaction, so even a long step keeps it.
  /// Once another call took the run over, the write fails instead.
  Future<T> _fenced<T>(
    _Run run,
    Future<T> Function(OwnerGraphScope scope) body,
  ) => _owned(run.owner, (scope) async {
    await _runs.renew(
      scope,
      ownerId: run.owner,
      runDigest: run.digest,
      fence: run.fence,
      until: clock.now().add(lease),
    );
    return body(scope);
  });

  /// Commits one item's step with its operation effects. A limit refusal
  /// leaves the item pending with that code.
  Future<bool> _commit(
    _Run run,
    _Item? item,
    OnboardingStep step,
    Future<({List<AgentOperationEffect> effects, void Function() apply})>
    Function(OwnerGraphScope scope)
    mutate,
  ) async {
    void Function()? apply;
    try {
      await _operations.commitChunk(
        run.call.operation,
        fence: run.call.fence,
        chunkIndex: run.chunks++,
        transact: (body) => _owned(run.owner, (_) => body()),
        mutate: () => _fenced(run, (scope) async {
          final result = await mutate(scope);
          apply = result.apply;
          return result.effects;
        }),
        settleBudget: () async {},
      );
    } on AgentChunkRefused catch (refusal) {
      item?.refusal = (
        code: refusal.code,
        retryAfterSeconds: refusal.retryAfterSeconds,
      );
      return false;
    }
    apply?.call();
    item?.performed.add(step);
    return true;
  }

  Future<bool> _createPeople(_Run run) async {
    var performed = false;
    for (final item in run.items) {
      if (item.halted || item.record.personId != null) continue;
      final target = item.plan.target;
      if (target is! OnboardingNewPerson) continue;
      performed |= await _commit(run, item, OnboardingStep.person, (
        scope,
      ) async {
        if (target.email case final email?) {
          // An unanswered check establishes neither identity nor absence.
          if (await _checks.checkImportedEmail(run.owner, email) == null) {
            throw AgentChunkRefused(
              OnboardingCode.rateLimited,
              retryAfterSeconds: _untilNextUtcDay(),
            );
          }
        }
        final String id;
        try {
          id = await _people.create(ownerId: run.owner, name: target.name);
        } on PhantomCapReachedException {
          throw const AgentChunkRefused(OnboardingCode.capReached);
        }
        if (target.email case final email?) {
          await _people.phantomContactsSet(
            ownerId: run.owner,
            id: id,
            emails: [email],
            keepContacts: true,
          );
        }
        await _runs.recordItem(
          scope,
          ownerId: run.owner,
          runDigest: run.digest,
          itemDigest: item.digest,
          personId: id,
        );
        return (
          effects: [_effect(AgentEffectKind.phantom, id, created: true)],
          apply: () => item.update(personId: id),
        );
      });
    }
    return performed;
  }

  Future<bool> _invite(_Run run) async {
    var performed = false;
    for (final item in run.items) {
      final id = item.record.personId;
      if (!item.active ||
          item.joining ||
          !item.plan.invite ||
          id == null ||
          !id.startsWith('PH') ||
          item.record.invitationDigest != null) {
        continue;
      }
      performed |= await _commit(run, item, OnboardingStep.invite, (
        scope,
      ) async {
        // A live link is returned as it is. Preparing a new one sends nothing,
        // but it is the run's one outward effect: it is charged to the
        // grant's daily budget.
        final live = (await _people.phantomInviteEnsureBatch(
          ownerId: run.owner,
          ids: [id],
          createMissing: false,
        )).single;
        final invite = live.code != null
            ? live
            : (await _budget.runOutward(
                principal: run.call.principal,
                now: clock.now(),
                units: 1,
                forward: false,
                perform: () async {
                  final invite = (await _people.phantomInviteEnsureBatch(
                    ownerId: run.owner,
                    ids: [id],
                  )).single;
                  return (value: invite, performed: invite.created ? 1 : 0);
                },
                refuse: (retry) => throw AgentChunkRefused(
                  OnboardingCode.rateLimited,
                  retryAfterSeconds: retry,
                ),
              )).value;
        final code = invite.code;
        if (code == null) {
          return (
            effects: [_effect(AgentEffectKind.phantom, id)],
            apply: () {},
          );
        }
        final digest = run.digester(['invitation', code]);
        await _runs.recordItem(
          scope,
          ownerId: run.owner,
          runDigest: run.digest,
          itemDigest: item.digest,
          invitationDigest: digest,
        );
        return (
          effects: [
            _effect(AgentEffectKind.invitation, id, created: invite.created),
          ],
          apply: () => item.update(invitationDigest: digest),
        );
      });
    }
    return performed;
  }

  Future<bool> _applyTags(_Run run) async {
    var performed = false;
    for (final item in run.items) {
      final id = item.record.personId;
      if (!item.active ||
          id == null ||
          item.plan.tags.isEmpty ||
          item.record.tagIds != null) {
        continue;
      }
      performed |= await _commit(run, item, OnboardingStep.tags, (
        scope,
      ) async {
        final existing = [...await _tags.list(ownerId: run.owner)];
        final effects = <AgentOperationEffect>[];
        final ids = <String>[];
        try {
          for (final name in item.plan.tags) {
            final key = name.trim().toLowerCase();
            var tag = existing
                .where((tag) => tag.name.trim().toLowerCase() == key)
                .firstOrNull;
            if (tag == null) {
              tag = await _tags.create(
                ownerId: run.owner,
                name: name,
                clientOpId: _uuid.v4(),
              );
              existing.add(tag);
              effects.add(_effect(AgentEffectKind.tag, tag.id, created: true));
            }
            if (!ids.contains(tag.id)) ids.add(tag.id);
          }
          await _tags.applyMemberOps(
            ownerId: run.owner,
            ops: [
              for (final tagId in ids)
                PersonTagMemberOp(
                  tagId: tagId,
                  personId: id,
                  add: true,
                  source: kPersonTagSourceManual,
                ),
            ],
            clientOpId: _uuid.v4(),
          );
        } on PeopleTagsException catch (error) {
          throw switch (error.peopleTagsCode) {
            PeopleTagsExceptionCode.tagLimitReached ||
            PeopleTagsExceptionCode.memberLimitReached =>
              const AgentChunkRefused(OnboardingCode.tagLimitReached),
            _ => error,
          };
        }
        await _runs.recordItem(
          scope,
          ownerId: run.owner,
          runDigest: run.digest,
          itemDigest: item.digest,
          tagIds: ids,
        );
        return (
          effects: [
            ...effects,
            for (final tagId in ids)
              AgentOperationEffect(
                kind: AgentEffectKind.tag,
                entityId: tagId,
                outcome: AgentEffectOutcome.linked,
              ),
          ],
          apply: () => item.update(tagIds: ids),
        );
      });
    }
    return performed;
  }

  Future<bool> _writeNotes(_Run run) async {
    var performed = false;
    for (final item in run.items) {
      final id = item.record.personId;
      final note = item.plan.note;
      if (!item.writable ||
          id == null ||
          note == null ||
          item.record.noteDigest != null) {
        continue;
      }
      performed |= await _commit(run, item, OnboardingStep.note, (
        scope,
      ) async {
        final subject = id.startsWith('PH')
            ? PersonSubject.phantom(id)
            : PersonSubject.user(id);
        final sections = await _notes.read(run.owner, subject);
        final own = sections
            .where((section) => section.phantom?.id == subject.phantomId)
            .firstOrNull
            ?.body;
        // Never replace what the owner wrote: add the run's note to it.
        final body = own == null || own.trim().isEmpty
            ? note
            : own.contains(note)
            ? own
            : '$own\n\n$note';
        try {
          if (body != own && !await _notes.upsert(run.owner, subject, body)) {
            throw IdNotFoundException(id: id);
          }
        } on PayloadTooLargeException {
          // The requested note fits alone but may not fit after appending.
          throw const AgentChunkRefused(OnboardingCode.capReached);
        }
        final digest = run.digester(['note', body]);
        await _runs.recordItem(
          scope,
          ownerId: run.owner,
          runDigest: run.digest,
          itemDigest: item.digest,
          noteDigest: digest,
        );
        return (
          effects: [
            AgentOperationEffect(
              kind: id.startsWith('PH')
                  ? AgentEffectKind.phantom
                  : AgentEffectKind.contact,
              entityId: id,
              outcome: AgentEffectOutcome.updated,
            ),
          ],
          apply: () => item.update(noteDigest: digest),
        );
      });
    }
    return performed;
  }

  Future<bool> _draftPost(_Run run) async {
    final body = run.plan.postBody;
    if (body == null || run.postId != null) return false;
    final key = run.call.operation;
    return run.postPerformed = await _commit(run, null, OnboardingStep.post, (
      scope,
    ) async {
      final id = await _work.run(
        actorUserId: run.owner,
        action: () async {
          // Posts start empty. Save the body in the same commit.
          final post = await _beacons.create(
            userId: run.owner,
            title: '',
            kind: BeaconKind.post,
            clientOpId: deriveAgentOperationKey(
              key.grantId,
              key.tool,
              key.operationId,
              0,
              64,
            ),
          );
          await _posts.updatePostDraft(
            authorId: run.owner,
            beaconId: post.id,
            body: body,
            forwardPolicy: BeaconForwardPolicyValue.open,
          );
          return post.id;
        },
      );
      final digest = run.digester(['post', body.trim()]);
      await _runs.recordPost(
        scope,
        ownerId: run.owner,
        runDigest: run.digest,
        postId: id,
        postDigest: digest,
      );
      return (
        effects: [_effect(AgentEffectKind.post, id, created: true)],
        apply: () => run
          ..postId = id
          ..postDigest = digest,
      );
    });
  }

  /// Arranges the run's tags on the Field once its people are tagged. Only
  /// unpinned people move, so nobody the owner placed is moved.
  Future<bool> _arrange(_Run run) async {
    if (!run.plan.arrange) return false;
    final ready = [
      for (final item in run.items)
        if (item.active &&
            !item.record.arranged &&
            item.record.personId != null &&
            (item.plan.tags.isEmpty || item.record.tagIds != null))
          item,
    ];
    if (ready.isEmpty) return false;
    final groups = {
      for (final item in run.items) ...?item.record.tagIds,
    }.toList();
    Future<void> record() => _fenced(run, (scope) async {
      final anchors = (await _runs.readOwnerView(run.owner, [
        for (final item in ready) item.record.personId!,
      ])).anchors;
      await _runs.recordArranged(
        scope,
        ownerId: run.owner,
        runDigest: run.digest,
        anchors: {
          for (final item in ready) item.digest: anchors[item.record.personId],
        },
      );
      for (final item in ready) {
        item.update(arranged: anchors[item.record.personId], wasArranged: true);
      }
    });
    if (groups.isEmpty) {
      await record();
    } else {
      final preview = await _field.preview(
        viewerId: run.owner,
        groups: [for (final tagId in groups) (tagId: tagId, personIds: null)],
      );
      try {
        await _field.apply(
          viewerId: run.owner,
          previewToken: preview.previewToken,
          complete: (_) => record(),
        );
      } on FieldConflict {
        // The owner moved something meanwhile: arrange on the next resume.
        return false;
      }
    }
    for (final item in ready) {
      item.performed.add(OnboardingStep.arrange);
    }
    return true;
  }

  OnboardingItemReport _report(
    _Progress run,
    _Item item,
    OnboardingOwnerView view,
  ) {
    final key = item.plan.itemKey;
    final id = item.record.personId;
    final phantom = id == null ? null : view.phantoms[id];
    if (item.unavailable ||
        (id != null &&
            (id.startsWith('PH')
                ? phantom == null
                : !view.accounts.contains(id)))) {
      return OnboardingItemReport(
        itemKey: key,
        status: OnboardingStatus.unavailable,
        intervention: OnboardingIntervention.personUnavailable,
        reason: _Reason.unavailable,
      );
    }
    final performed = [
      for (final step in OnboardingStep.values)
        if (item.performed.contains(step)) step,
    ];
    final tagIds = item.record.tagIds ?? const <String>[];
    if (id == null) {
      return OnboardingItemReport(
        itemKey: key,
        status: OnboardingStatus.pending,
        refusal: item.refusal,
        performed: performed,
      );
    }
    // A merge changes the reported person, not the subject of the note.
    final hasNote = (view.notes[id] ?? '').isNotEmpty;
    if (phantom != null && phantom.merged) {
      final joined = phantom.mergedUserId;
      return OnboardingItemReport(
        itemKey: key,
        status: joined == null
            ? OnboardingStatus.unavailable
            : OnboardingStatus.changed,
        personId: joined,
        personState: OnboardingPersonState.merged,
        tagIds: tagIds,
        note: joined != null && hasNote,
        performed: performed,
        intervention: joined == null
            ? OnboardingIntervention.personUnavailable
            : null,
        reason: joined == null ? _Reason.unavailable : _Reason.merged,
      );
    }
    final joining = phantom?.joining ?? false;
    final conflicts = <String>[];
    final changes = <String>[];
    if (item.record.invitationDigest case final invited? when !joining) {
      final live = phantom?.liveCode;
      if (live == null) {
        conflicts.add(_Reason.linkDeleted);
      } else if (run.digester(['invitation', live]) != invited) {
        changes.add(_Reason.linkRotated);
      }
    }
    if (joining) changes.add(_Reason.joining);
    if (item.record.tagIds case final ids?
        when !(view.memberships[id] ?? const {}).containsAll(ids)) {
      conflicts.add(_Reason.tagRemoved);
    }
    if (item.record.noteDigest case final digest?
        when run.digester(['note', view.notes[id] ?? '']) != digest) {
      conflicts.add(_Reason.noteEdited);
    }
    if (item.record.anchor case final placed? when view.anchors[id] != placed) {
      conflicts.add(_Reason.moved);
    }
    final pending =
        item.refusal != null ||
        (item.plan.invite &&
            id.startsWith('PH') &&
            !joining &&
            item.record.invitationDigest == null) ||
        (item.plan.tags.isNotEmpty && item.record.tagIds == null) ||
        (item.plan.note != null && item.record.noteDigest == null) ||
        (run.plan.arrange && !item.record.arranged);
    final unknownDraft =
        item.plan.external == OnboardingExternalOutcome.unknown;
    final OnboardingStatus status;
    final OnboardingIntervention? intervention;
    final String? reason;
    if (conflicts.isNotEmpty) {
      status = OnboardingStatus.conflict;
      intervention = OnboardingIntervention.conflict;
      reason = conflicts.join(' ');
    } else if (unknownDraft) {
      status = OnboardingStatus.pending;
      intervention = OnboardingIntervention.checkExternalDraft;
      reason = _Reason.checkExternalDraft;
    } else if (pending) {
      status = OnboardingStatus.pending;
      intervention = null;
      reason = null;
    } else if (changes.isNotEmpty) {
      status = OnboardingStatus.changed;
      intervention = null;
      reason = changes.join(' ');
    } else {
      status = OnboardingStatus.done;
      intervention = null;
      reason = null;
    }
    return OnboardingItemReport(
      itemKey: key,
      status: status,
      personId: id,
      personState: !id.startsWith('PH')
          ? OnboardingPersonState.account
          : joining
          ? OnboardingPersonState.joining
          : OnboardingPersonState.privatePerson,
      inviteCode: phantom?.liveCode ?? (joining ? phantom?.acceptedCode : null),
      tagIds: tagIds,
      note: hasNote,
      performed: performed,
      refusal: status == OnboardingStatus.pending ? item.refusal : null,
      intervention: intervention,
      reason: reason,
    );
  }

  Future<OnboardingPostReport?> _postReport(_Progress run) async {
    if (run.plan.postBody == null) return null;
    final id = run.postId;
    if (id == null) {
      return OnboardingPostReport(status: 'pending', refusal: run.postRefusal);
    }
    final post = await _runs.readPost(run.owner, id);
    return switch (post) {
      null => const OnboardingPostReport(
        status: 'unavailable',
        intervention: OnboardingIntervention.personUnavailable,
        reason: _Reason.postDeleted,
      ),
      (published: true, body: _) => OnboardingPostReport(
        status: 'changed',
        postId: id,
        reason: _Reason.postPublished,
      ),
      (:final body, published: false)
          when run.digester(['post', body.trim()]) != run.postDigest =>
        OnboardingPostReport(
          status: 'conflict',
          postId: id,
          intervention: OnboardingIntervention.conflict,
          reason: _Reason.postEdited,
        ),
      _ => OnboardingPostReport(
        status: 'draft',
        postId: id,
        performed: run.postPerformed,
      ),
    };
  }

  static String _reportDigest(_Run run, OnboardingItemReport report) =>
      run.digester([
        'report',
        report.status.name,
        report.personId,
        report.personState?.name,
        report.inviteCode,
        report.tagIds,
        report.note,
        report.refusal?.code,
        report.intervention?.name,
        report.reason,
      ]);

  static bool _available(OnboardingOwnerView view, String id, String owner) =>
      id.startsWith('PH')
      ? view.phantoms.containsKey(id)
      : id != owner && view.accounts.contains(id);

  static AgentOperationEffect _effect(
    AgentEffectKind kind,
    String id, {
    bool created = false,
  }) => AgentOperationEffect(
    kind: kind,
    entityId: id,
    outcome: created ? AgentEffectOutcome.created : AgentEffectOutcome.skipped,
  );

  static int _untilNextUtcDay() {
    final now = clock.now().toUtc();
    final next = DateTime.utc(now.year, now.month, now.day + 1);
    return max(1, next.difference(now).inSeconds);
  }

  Future<T> _owned<T>(
    String owner,
    Future<T> Function(OwnerGraphScope scope) body,
  ) => _ownerGraph.run({owner}, owner, body);

  static String Function(List<Object?>) _digester(String owner) =>
      (parts) =>
          sha256.convert(utf8.encode(jsonEncode([owner, ...parts]))).toString();
}

abstract final class _Reason {
  static const unavailable = 'This person is not available to you.';
  static const merged =
      'They accepted the invitation and joined Tentura with this account.';
  static const joining =
      'They accepted the invitation; their account is being linked.';
  static const linkRotated = 'You replaced the personal link.';
  static const linkDeleted =
      'You deleted the personal link; it is not reissued.';
  static const tagRemoved = 'You removed a tag the run added.';
  static const noteEdited = 'You changed the note since the run wrote it.';
  static const moved = 'You moved or pinned this person on the Field.';
  static const checkExternalDraft =
      'Check whether the external draft exists before retrying; the link '
      'is kept and the invitation is not marked sent.';
  static const postDeleted = 'The Post draft was deleted.';
  static const postPublished = 'The Post was published.';
  static const postEdited =
      'You changed the Post draft since the run wrote it.';
}

/// Only an active run has the operation and lease needed by write steps.
final class _Run extends _Progress {
  _Run(OnboardingPlan plan, this.call, String Function(List<Object?>) digester)
    : chunks = call.firstChunk,
      super(plan, call.principal.userId, digester);

  final OnboardingCall call;
  late final int fence;
  int chunks;
}

class _Progress {
  _Progress(this.plan, this.owner, this.digester)
    : digest = digester(['run', plan.runKey]),
      items = [
        for (final item in plan.items)
          _Item(item, digester(['item', plan.runKey, item.itemKey])),
      ];

  final OnboardingPlan plan;
  final String Function(List<Object?>) digester;
  final String owner;
  final String digest;
  final List<_Item> items;
  Iterable<String> get itemDigests => items.map((item) => item.digest);

  void restore(OnboardingRunSnapshot snapshot) {
    for (final item in items) {
      item.record = snapshot.items[item.digest] ?? onboardingNewItem;
    }
    postId = snapshot.postId;
    postDigest = snapshot.postDigest;
  }

  String? postId;
  String? postDigest;
  bool postPerformed = false;
  OnboardingRefusal? postRefusal;

  Set<String> get personIds => {
    for (final item in items) ...[
      ?item.record.personId,
      if (item.plan.target case OnboardingKnownPerson(:final id)) id,
    ],
  };
}

final class _Item {
  _Item(this.plan, this.digest);

  final OnboardingItemPlan plan;
  final String digest;
  OnboardingItemRecord record = onboardingNewItem;
  bool unavailable = false;
  bool merged = false;
  bool joining = false;
  OnboardingRefusal? refusal;
  final performed = <OnboardingStep>{};

  bool get halted => unavailable || refusal != null;
  bool get active => !halted && !merged;

  /// A full tag refuses only the tags; the person's other steps still run.
  bool get writable =>
      active ||
      (!unavailable &&
          !merged &&
          refusal?.code == OnboardingCode.tagLimitReached);

  void update({
    String? personId,
    String? invitationDigest,
    List<String>? tagIds,
    String? noteDigest,
    OnboardingPoint? arranged,
    bool wasArranged = false,
  }) => record = (
    personId: personId ?? record.personId,
    invitationDigest: invitationDigest ?? record.invitationDigest,
    tagIds: tagIds ?? record.tagIds,
    noteDigest: noteDigest ?? record.noteDigest,
    arranged: wasArranged || record.arranged,
    anchor: wasArranged ? arranged : record.anchor,
    reportDigest: record.reportDigest,
    changedRevision: record.changedRevision,
  );
}
