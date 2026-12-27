import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/availability_line.dart';
import 'package:tentura_root/domain/enums.dart';

import '../bloc/profile_cubit.dart';

/// Local calendar midnight for [showDatePicker] bounds (y/m/d only; not `toLocal()` on availability).
@visibleForTesting
DateTime availabilityPickerLocalDate(DateTime utcCalendarDate) =>
    DateTime(utcCalendarDate.year, utcCalendarDate.month, utcCalendarDate.day);

Future<void> showAvailabilitySheet(
  BuildContext context, {
  ProfileCubit? profileCubit,
  DateTime Function()? clock,
}) {
  final cubit = profileCubit ?? GetIt.I<ProfileCubit>();
  return showTenturaAdaptiveSheet<void>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => AvailabilitySheetBody(
      profileCubit: cubit,
      clock: clock,
    ),
  );
}

enum _PausePreset {
  tomorrow('availability_preset_tomorrow'),
  weekend('availability_preset_weekend'),
  oneWeek('availability_preset_one_week'),
  oneMonth('availability_preset_one_month'),
  pickDate('availability_preset_pick_date');

  const _PausePreset(this.key);

  final String key;

  String label(L10n l10n) => switch (this) {
    tomorrow => l10n.availabilityPresetTomorrow,
    weekend => l10n.availabilityPresetThisWeekend,
    oneWeek => l10n.availabilityPresetOneWeek,
    oneMonth => l10n.availabilityPresetOneMonth,
    pickDate => l10n.availabilityPresetPickDate,
  };
}

/// Sheet body — exposed for widget tests via [showAvailabilitySheet].
class AvailabilitySheetBody extends StatefulWidget {
  const AvailabilitySheetBody({
    required this.profileCubit,
    this.clock,
    super.key,
  });

  final ProfileCubit profileCubit;
  final DateTime Function()? clock;

  @override
  State<AvailabilitySheetBody> createState() => _AvailabilitySheetBodyState();
}

class _AvailabilitySheetBodyState extends State<AvailabilitySheetBody> {
  DateTime? _selectedResumeOn;
  _PausePreset? _selectedPreset;
  bool _localLimitedInFlight = false;
  bool _localPauseInFlight = false;
  bool _localResumeInFlight = false;

  ProfileCubit get _cubit => widget.profileCubit;

  DateTime get _todayUtc => availabilityTodayUtc(widget.clock);

  bool get _isPaused =>
      _cubit.state.profile.availability.effectiveOn(_todayUtc) ==
      AvailabilityView.paused;

  Future<void> _onLimitedChanged(bool value) async {
    if (_localLimitedInFlight || _cubit.isAvailabilityLimitedInFlight) return;
    setState(() => _localLimitedInFlight = true);
    try {
      await _cubit.setAvailabilityLimited(value);
    } finally {
      if (mounted) setState(() => _localLimitedInFlight = false);
    }
  }

  void _select(_PausePreset preset) {
    final resumeOn = switch (preset) {
      _PausePreset.tomorrow => availabilityTomorrowPreset(_todayUtc),
      _PausePreset.weekend => availabilityThisWeekendPreset(_todayUtc),
      _PausePreset.oneWeek => availabilityOneWeekPreset(_todayUtc),
      _PausePreset.oneMonth => availabilityOneMonthPreset(_todayUtc),
      _PausePreset.pickDate => null,
    };
    if (resumeOn == null) {
      unawaited(_pickDate());
      return;
    }
    setState(() {
      _selectedPreset = preset;
      _selectedResumeOn = resumeOn;
    });
  }

  Future<void> _pickDate() async {
    if (_localPauseInFlight || _cubit.isAvailabilityPauseInFlight) return;
    final l10n = L10n.of(context)!;
    final tomorrowUtc = availabilityTomorrowPreset(_todayUtc);
    final maxUtc = availabilityMaxResumeOn(_todayUtc);
    final picked = await showDatePicker(
      context: context,
      helpText: l10n.availabilityDatePickerTitle,
      initialDate: availabilityPickerLocalDate(tomorrowUtc),
      firstDate: availabilityPickerLocalDate(tomorrowUtc),
      lastDate: availabilityPickerLocalDate(maxUtc),
    );
    if (!mounted || picked == null) return;
    setState(() {
      _selectedPreset = _PausePreset.pickDate;
      _selectedResumeOn = utcCalendarDateFromLocalPicker(picked);
    });
  }

  Future<void> _onPausePressed() async {
    final resumeOn = _selectedResumeOn;
    if (resumeOn == null ||
        _localPauseInFlight ||
        _cubit.isAvailabilityPauseInFlight) {
      return;
    }
    setState(() => _localPauseInFlight = true);
    try {
      await _cubit.pauseAvailability(resumeOn);
      if (!mounted) return;
      final profile = _cubit.state.profile;
      if (profile.availability.effectiveOn(_todayUtc) ==
              AvailabilityView.paused &&
          profile.availability.resumeOn == resumeOn) {
        Navigator.of(context).pop();
      }
    } finally {
      if (mounted) setState(() => _localPauseInFlight = false);
    }
  }

  Future<void> _onResumePressed() async {
    if (_localResumeInFlight || _cubit.isAvailabilityResumeInFlight) return;
    setState(() => _localResumeInFlight = true);
    try {
      await _cubit.resumeAvailability();
      if (!mounted) return;
      if (_cubit.state.profile.availability.effectiveOn(_todayUtc) !=
          AvailabilityView.paused) {
        Navigator.of(context).pop();
      }
    } finally {
      if (mounted) setState(() => _localResumeInFlight = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final tt = context.tt;

    return BlocBuilder<ProfileCubit, ProfileState>(
      bloc: _cubit,
      builder: (context, state) {
        final availability = state.profile.availability;
        final limitedInFlight =
            _localLimitedInFlight || _cubit.isAvailabilityLimitedInFlight;
        final pauseInFlight =
            _localPauseInFlight || _cubit.isAvailabilityPauseInFlight;
        final resumeInFlight =
            _localResumeInFlight || _cubit.isAvailabilityResumeInFlight;
        final selectedResumeOn = _selectedResumeOn;
        final echoWhen = selectedResumeOn == null
            ? null
            : availabilityWhenLabel(l10n, selectedResumeOn, _todayUtc);

        return TenturaSheetBody.form(
          header: TenturaSheetHeader(title: l10n.availabilitySheetTitle),
          footer: TenturaSheetActions(
            cancelLabel: l10n.buttonCancel,
            onCancel: () => Navigator.of(context).maybePop(),
            primaryKey: const Key('availability_pause_button'),
            primaryLabel: l10n.availabilityPauseAction,
            onPrimary: selectedResumeOn == null || pauseInFlight
                ? null
                : _onPausePressed,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                key: const Key('availability_limited_switch'),
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.availabilityLimitedSwitchTitle),
                subtitle: Text(l10n.availabilityLimitedSwitchDescription),
                value: availability.isLimited,
                onChanged: limitedInFlight ? null : _onLimitedChanged,
              ),
              SizedBox(height: tt.rowGap),
              const TenturaHairlineDivider(),
              SizedBox(height: tt.rowGap),
              Text(
                l10n.availabilityPauseSectionTitle,
                style: textTheme.titleSmall,
              ),
              SizedBox(height: tt.tightGap),
              Text(
                l10n.availabilityPauseSectionDescription,
                style: textTheme.bodyMedium,
              ),
              if (_isPaused)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TenturaTextAction(
                    key: const Key('availability_resume_now'),
                    label: l10n.availabilityResumeNow,
                    flushStart: true,
                    onPressed: resumeInFlight ? null : _onResumePressed,
                  ),
                ),
              SizedBox(height: tt.rowGap),
              Wrap(
                spacing: tt.iconTextGap,
                runSpacing: tt.iconTextGap,
                children: [
                  for (final preset in _PausePreset.values)
                    _PresetButton(
                      key: Key(preset.key),
                      label: preset.label(l10n),
                      selected: preset == _selectedPreset,
                      onPressed: pauseInFlight ? null : () => _select(preset),
                    ),
                ],
              ),
              if (echoWhen != null) ...[
                SizedBox(height: tt.rowGap),
                TenturaStatusText(
                  l10n.availabilityResumeEcho(echoWhen),
                  maxLines: null,
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _PresetButton extends StatelessWidget {
  const _PresetButton({
    required this.label,
    required this.selected,
    required this.onPressed,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final scheme = Theme.of(context).colorScheme;
    return MergeSemantics(
      child: Semantics(
        selected: selected,
        child: OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            minimumSize: Size(0, tt.buttonHeight),
            padding: EdgeInsets.symmetric(
              horizontal: tt.screenHPadding,
              vertical: tt.rowGap,
            ),
            backgroundColor: selected ? scheme.secondaryContainer : null,
            foregroundColor: selected ? scheme.onSecondaryContainer : null,
            side: selected ? BorderSide.none : null,
          ),
          child: Text(label),
        ),
      ),
    );
  }
}
