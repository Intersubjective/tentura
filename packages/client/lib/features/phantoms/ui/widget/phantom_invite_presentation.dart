import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:tentura/app/di/phantom_actions.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/dialog/share_code_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/share_link.dart';

import '../../domain/entity/phantom.dart';

String? phantomInviteAge(Phantom person, DateTime now, L10n l10n) {
  final sentAt = person.inviteCreatedAt;
  if (person.inviteState != PhantomInviteState.live || sentAt == null) {
    return null;
  }
  return l10n.personPanelInviteAge(math.max(0, now.difference(sentAt).inDays));
}

Future<void> copyPhantomInviteLink(
  BuildContext context, {
  required String id,
  bool rotate = false,
}) async {
  final code = await PhantomActions().invite(id, rotate: rotate);
  if (context.mounted) {
    await copyShareLink(context, link: inviteShareUri(code).toString());
  }
}

Future<void> sharePlaceholderRequest(
  BuildContext context, {
  required String phantomId,
  required String beaconId,
  String? note,
}) async {
  final link = await PhantomActions().forwardRequest(
    phantomId: phantomId,
    beaconId: beaconId,
    note: note,
  );
  if (!context.mounted) return;
  await ShareCodeDialog.show(
    context,
    header: L10n.of(context)!.forwardInviteDialogTitle,
    link: link,
  );
}

Future<String?> pickPlaceholderForwardItem(
  BuildContext context, {
  required String title,
  required String empty,
  required List<({String id, String name})> items,
  String? searchHint,
}) {
  var query = '';
  return showTenturaAdaptiveSheet<String>(
    context: context,
    useRootNavigator: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final tt = context.tt;
        final filtered = query.isEmpty
            ? items
            : items
                  .where((item) => item.name.toLowerCase().contains(query))
                  .toList();
        final message = items.isEmpty
            ? empty
            : filtered.isEmpty
            ? L10n.of(context)!.constellationFieldSearchEmpty
            : null;
        return TenturaSheetBody.sliver(
          header: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TenturaSheetHeader(title: title),
              if (searchHint != null && items.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    tt.screenHPadding,
                    0,
                    tt.screenHPadding,
                    tt.rowGap,
                  ),
                  child: TenturaSearchField(
                    hintText: searchHint,
                    onChanged: (value) =>
                        setState(() => query = value.trim().toLowerCase()),
                  ),
                ),
            ],
          ),
          scrollViewBuilder: (sliver) =>
              CustomScrollView(shrinkWrap: true, slivers: [sliver]),
          sliver: message != null
              ? SliverToBoxAdapter(child: Text(message))
              : SliverList.builder(
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final item = filtered[index];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(item.name),
                      onTap: () => Navigator.of(context).pop(item.id),
                    );
                  },
                ),
        );
      },
    ),
  );
}
