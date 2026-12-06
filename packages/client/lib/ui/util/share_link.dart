import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../l10n/l10n.dart';
import '../message/common_messages.dart';
import 'copy_text_to_clipboard.dart';
import 'ui_utils.dart';

enum ShareLinkOutcome { shared, copied, cancelled, failed }

Future<void> copyShareLink(
  BuildContext context, {
  required String link,
  String? text,
}) async {
  final outcome = await copyShareLinkWithOutcome(
    context,
    link: link,
    text: text,
  );
  if (context.mounted) _showCopyFeedback(context, outcome);
}

void _showCopyFeedback(BuildContext context, ShareLinkOutcome outcome) {
  showSnackBar(
    context,
    text:
        (outcome == ShareLinkOutcome.copied
                ? const LinkCopiedToClipboardMessage()
                : const LinkCopyFailedMessage())
            .toL10n(L10n.of(context)!.localeName),
  );
}

Future<void> shareLink(
  BuildContext context, {
  required String link,
  String? subject,
  String? text,
}) async {
  final outcome = await shareLinkWithOutcome(
    context,
    link: link,
    subject: subject,
    text: text,
  );
  if (!context.mounted) return;
  switch (outcome) {
    case ShareLinkOutcome.copied || ShareLinkOutcome.failed:
      _showCopyFeedback(context, outcome);
    case ShareLinkOutcome.shared || ShareLinkOutcome.cancelled:
      break;
  }
}

Future<ShareLinkOutcome> copyShareLinkWithOutcome(
  BuildContext _, {
  required String link,
  String? text,
}) async {
  final copied = await copyTextToClipboard(text ?? link);
  return copied ? ShareLinkOutcome.copied : ShareLinkOutcome.failed;
}

Future<ShareLinkOutcome> shareLinkWithOutcome(
  BuildContext context, {
  required String link,
  String? subject,
  String? text,
}) async {
  final box = context.findRenderObject();
  final origin = box is RenderBox && box.hasSize
      ? box.localToGlobal(Offset.zero) & box.size
      : null;
  try {
    final result = await SharePlus.instance.share(
      ShareParams(
        subject: subject,
        title: L10n.of(context)!.shareLink,
        uri: text == null ? Uri.parse(link) : null,
        text: text,
        mailToFallbackEnabled: false,
        sharePositionOrigin: origin,
      ),
    );
    switch (result.status) {
      case ShareResultStatus.success:
        return ShareLinkOutcome.shared;
      case ShareResultStatus.dismissed:
        return ShareLinkOutcome.cancelled;
      case ShareResultStatus.unavailable:
        break;
    }
  } on Exception {
    // A platform that cannot open its share sheet can still copy the content.
  }
  if (!context.mounted) return ShareLinkOutcome.failed;
  return copyShareLinkWithOutcome(context, link: link, text: text);
}
