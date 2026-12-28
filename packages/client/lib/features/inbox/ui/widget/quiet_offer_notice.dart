import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../../domain/use_case/quiet_offers_case.dart';
import '../bloc/activity_feedback_host.dart';
import '../bloc/quiet_offer_cubit.dart';

/// The question about quiet forwards below Activity, a [TenturaNotice] with
/// its answers. It hands the question to the [ActivityFeedbackHost] and shows
/// it when the host has nothing else up, so it takes no part in the snack
/// bars that any screen may clear.
class QuietOfferNotice extends StatefulWidget {
  const QuietOfferNotice({super.key});

  @override
  State<QuietOfferNotice> createState() => _QuietOfferNoticeState();
}

class _QuietOfferNoticeState extends State<QuietOfferNotice> {
  final _host = GetIt.I<ActivityFeedbackHost>();
  QuietQuestion? _asked;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Also in another language, once that is chosen.
    _ask(context.read<QuietOfferCubit>().state);
  }

  @override
  void dispose() {
    _withdraw();
    super.dispose();
  }

  void _withdraw() {
    if (_asked case final asked?) _host.withdrawQuiet(asked);
    _asked = null;
  }

  void _ask(NamedQuietOffer? offer) {
    final l10n = L10n.of(context)!;
    _withdraw();
    if (offer == null) return;
    final cubit = context.read<QuietOfferCubit>();
    _asked = _host.offerQuiet(
      text: l10n.quietOfferQuestion(offer.sender.shownName),
      actions: [
        (
          label: l10n.quietOfferAccept,
          onPressed: () => unawaited(cubit.accept(offer)),
        ),
        (
          label: l10n.quietOfferDecline,
          onPressed: () => unawaited(cubit.decline(offer)),
        ),
      ],
      link: (
        label: l10n.quietOfferSettingsLink,
        onPressed: () => unawaited(_openSetting(cubit)),
      ),
      onClose: () => cubit.dismiss(offer),
    );
  }

  static Future<void> _openSetting(QuietOfferCubit cubit) async {
    await GetIt.I<AppNavigator>().openIgnoredForwardsSetting();
    cubit.reask();
  }

  @override
  Widget build(BuildContext context) =>
      BlocListener<QuietOfferCubit, NamedQuietOffer?>(
        listener: (_, offer) => _ask(offer),
        child: TenturaAnimatedHeight(
          child: ValueListenableBuilder(
            valueListenable: _host.question,
            builder: (context, question, _) => question == null
                ? const SizedBox.shrink()
                : _notice(context, question),
          ),
        ),
      );

  Widget _notice(BuildContext context, QuietQuestion question) {
    final tt = context.tt;
    return Padding(
      padding: EdgeInsets.only(bottom: tt.rowGap),
      child: TenturaNotice.inset(
        title: question.text,
        trailing: switch (question.onClose) {
          final onClose? => IconButton(
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: onClose,
            icon: const Icon(Icons.close),
          ),
          null => null,
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: tt.rowGap,
              children: [
                for (final action in question.actions)
                  TenturaTextAction(
                    label: action.label,
                    onPressed: action.onPressed,
                    flushStart: true,
                    inActionRow: true,
                  ),
              ],
            ),
            if (question.link case final link?)
              TenturaTextAction(
                label: link.label,
                onPressed: link.onPressed,
                tone: TenturaTone.neutral,
                flushStart: true,
                inActionRow: true,
              ),
          ],
        ),
      ),
    );
  }
}
