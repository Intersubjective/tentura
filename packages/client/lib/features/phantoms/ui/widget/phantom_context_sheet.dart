import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'phantom_context_panel.dart';
import 'phantom_field_builder.dart';

Future<void> showPhantomContextSheet(
  BuildContext context, {
  required String id,
  required String displayName,
  String? status,
  bool linked = false,
}) {
  final store = PhantomFieldAccess.enabled;
  final tags = GetIt.I.maybeGet<PeopleTagsCase>();
  return showTenturaAdaptiveSheet<void>(
    context: context,
    useRootNavigator: true,
    showSnackBars: true,
    focusDialogOnOpen: true,
    builder: (context) {
      void close() => Navigator.of(context).pop();

      Widget summary() => PhantomContextPanel.summary(
        displayName: displayName,
        status: status ?? L10n.of(context)!.constellationPhantomStatus,
        onClose: close,
      );

      return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: store == null || linked
            ? summary()
            : PhantomFieldBuilder(
                builder: (_, field) {
                  final person = field?.phantoms.firstWhereOrNull(
                    (person) => person.id == id,
                  );
                  if (person == null) return summary();
                  return StreamBuilder<void>(
                    stream: tags?.changes,
                    builder: (_, _) => PhantomContextPanel(
                      person: person,
                      tags: [
                        for (final tag in tags?.tags ?? const <PersonTag>[])
                          if (person.ownTagIds.contains(tag.id)) tag,
                      ],
                      nowUtc: store.nowUtc(),
                      linkCandidates: () => [
                        for (final peer
                            in store.field?.peers ??
                                const <ConstellationPerson>[])
                          if (peer.pinState != 'tombstone')
                            if (peer.displayName case final name?
                                when name.isNotEmpty)
                              (id: peer.id, name: name),
                      ],
                      onChanged: () async {
                        await store.refresh();
                        if (context.mounted &&
                            store.field?.phantoms.any(
                                  (person) => person.id == id,
                                ) ==
                                false) {
                          close();
                        }
                      },
                      onClose: close,
                    ),
                  );
                },
              ),
      );
    },
  );
}
