import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/constellation_field.dart';
import '../bloc/constellation_cubit.dart';

/// Why a bond or temporary person is on the viewer's field: the Request the
/// two work on together, or the Request that makes them visible for now.
/// Nothing for anyone else.
class ConstellationPresenceLine extends StatelessWidget {
  const ConstellationPresenceLine({required this.text, super.key});

  final String text;

  static String? textFor(
    ConstellationCubit cubit,
    L10n l10n,
    String personId,
  ) => switch (cubit.fieldPersonById(personId)) {
    ConstellationPerson(
      fieldMembership: ConstellationFieldMembership.bond,
      bondContexts: [final request, ...],
    ) =>
      l10n.peopleTagsWorkingTogether(request.title),
    ConstellationPerson(
      fieldMembership: ConstellationFieldMembership.temporary,
      temporaryBeaconId: final requestId?,
    ) =>
      switch (cubit.requestById(requestId)) {
        final request? => l10n.peopleTagsTemporary(request.title),
        null => null,
      },
    _ => null,
  };

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: context.tt.tightGap),
    child: Text(text, style: TenturaText.bodySmall(context.tt.textMuted)),
  );
}
