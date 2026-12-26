import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../domain/entity/joiner_review.dart';
import '../../domain/port/phantom_repository_port.dart';

class JoinerReviewScreen extends StatefulWidget {
  const JoinerReviewScreen({
    required this.review,
    required this.repository,
    required this.onPendingChanged,
    this.acceptedOwnerId,
    super.key,
  });

  final JoinerReview review;
  final PhantomRepositoryPort repository;
  final ValueChanged<bool> onPendingChanged;
  final String? acceptedOwnerId;

  @override
  State<JoinerReviewScreen> createState() => _JoinerReviewScreenState();
}

class _JoinerReviewScreenState extends State<JoinerReviewScreen> {
  late var _proposals = widget.review.pendingProposals;
  bool _saving = false;

  @override
  void didUpdateWidget(JoinerReviewScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.review != oldWidget.review) {
      _proposals = widget.review.pendingProposals;
    }
  }

  void _dismissOnEscape() {
    if (_saving) return;
    Navigator.of(context).maybePop();
  }

  Future<void> _confirmRemoval() async {
    final l10n = L10n.of(context)!;
    final confirmed = await TenturaConfirmDialog.show(
      context: context,
      title: l10n.joinerReviewRemove,
      content: l10n.joinerReviewRemoveEffect,
      confirmLabel: l10n.buttonRemove,
      destructive: true,
    );
    if (confirmed == true && mounted) {
      await _write(widget.repository.removeFromMaps);
    }
  }

  Future<void> _write(
    Future<void> Function() action, {
    String? proposalId,
  }) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await action();
      if (!mounted) return;
      setState(() {
        _proposals = [
          for (final proposal in _proposals)
            if (proposalId != null && proposal.id != proposalId) proposal,
        ];
      });
      final removed = proposalId == null;
      widget.onPendingChanged(
        _proposals.isNotEmpty || (!removed && widget.review.owners.isNotEmpty),
      );
      if (removed) {
        showSnackBarOn(
          ScaffoldMessenger.of(context),
          text: L10n.of(context)!.joinerReviewRemovalSent,
        );
      }
    } on Exception {
      if (mounted) {
        final l10n = L10n.of(context)!;
        showSnackBarOn(
          ScaffoldMessenger.of(context),
          text: l10n.errorGenericAction,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final tt = context.tt;
    final owners = widget.review.owners;
    final acceptedOwner = owners
        .where((owner) => owner.id == widget.acceptedOwnerId)
        .firstOrNull;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _dismissOnEscape,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: SafeArea(
            child: TenturaContentColumn(
              child: SingleChildScrollView(
                padding: tt.cardPadding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (acceptedOwner != null) ...[
                      TenturaNotice(
                        message: l10n.joinerReviewInviteAccepted(
                          acceptedOwner.title,
                        ),
                        tone: TenturaTone.good,
                      ),
                      SizedBox(height: tt.sectionGap),
                    ],
                    if (owners.isNotEmpty) ...[
                      Text(
                        l10n.joinerReviewOwners(owners.length),
                        style: theme.textTheme.headlineSmall,
                      ),
                      for (final owner in owners)
                        Padding(
                          padding: EdgeInsets.only(top: tt.rowGap),
                          child: Text(owner.title),
                        ),
                      SizedBox(height: tt.sectionGap),
                    ],
                    for (final proposal in _proposals) ...[
                      TenturaTechCard(
                        key: ValueKey(proposal.id),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.joinerReviewQuestion,
                              style: theme.textTheme.titleMedium,
                            ),
                            Text(proposal.ownerTitle),
                            SizedBox(height: tt.rowGap),
                            Wrap(
                              spacing: tt.rowGap,
                              children: [
                                OutlinedButton(
                                  onPressed: _answer(proposal, confirm: true),
                                  child: Text(l10n.joinerReviewConfirm),
                                ),
                                TextButton(
                                  onPressed: _answer(proposal, confirm: false),
                                  child: Text(l10n.joinerReviewReject),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: tt.cardGap),
                    ],
                    TenturaActionGroup(
                      children: [
                        FilledButton(
                          onPressed: _saving
                              ? null
                              : () => Navigator.of(context).pop(),
                          child: Text(l10n.joinerReviewContinue),
                        ),
                        TextButton(
                          onPressed: _saving ? null : _confirmRemoval,
                          style: TextButton.styleFrom(
                            foregroundColor: theme.colorScheme.error,
                          ),
                          child: Text(l10n.joinerReviewRemove),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  VoidCallback? _answer(
    JoinerReviewProposal proposal, {
    required bool confirm,
  }) => _saving
      ? null
      : () => _write(
          () => widget.repository.answerLinkProposal(
            id: proposal.id,
            confirm: confirm,
          ),
          proposalId: proposal.id,
        );
}
