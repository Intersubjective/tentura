part of '_migrations.dart';

/// Mutable selections, not evidence. A cancelled review cannot contribute
/// selections to the next epoch, even for the same helper.
final m0396 = Migration('0396', [
  '''
CREATE TABLE public.beacon_closure_acknowledgement (
    beacon_id text NOT NULL,
    epoch integer NOT NULL,
    subject_id text NOT NULL,
    evaluator_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
    tag_slug text NOT NULL,
    PRIMARY KEY (beacon_id, epoch, subject_id, evaluator_id, tag_slug),
    FOREIGN KEY (beacon_id, epoch, subject_id)
      REFERENCES public.beacon_closure_member(beacon_id, epoch, user_id) ON DELETE CASCADE,
    CHECK (evaluator_id <> subject_id)
)
''',
]);
