import 'package:flutter/material.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';

import '../bloc/settings_cubit.dart';
import '../widget/chat_background_tile.dart';

/// Settings > Chat background: a preview, the colours and the patterns.
@RoutePage()
class ChatBackgroundScreen extends StatelessWidget {
  const ChatBackgroundScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return HomeRailFrame(
      selectedTab: HomeTab.me,
      child: Scaffold(
        appBar: TenturaTopBar.of(
          context,
          leading: const AutoLeadingWithFallback(fallbackPath: kPathSettings),
          title: Text(l10n.chatBackgroundTitle),
        ),
        body: SafeArea(
          child: TenturaContentColumn(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(tt.screenHPadding),
              child:
                  BlocSelector<
                    SettingsCubit,
                    SettingsState,
                    TenturaChatBackgroundStyle
                  >(
                    selector: (state) => state.chatBackground,
                    builder: (context, style) {
                      final cubit = context.read<SettingsCubit>();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _Preview(style: style),
                          TenturaSectionHeader(
                            spacing: SectionSpacing.separated,
                            label: l10n.chatBackgroundTintHeading,
                            helperText: chatTintLabel(l10n, style.tint),
                          ),
                          Wrap(
                            spacing: tt.iconTextGap,
                            runSpacing: tt.iconTextGap,
                            children: [
                              for (final tint in TenturaChatTint.values)
                                _Option(
                                  label: chatTintLabel(l10n, tint),
                                  selected: tint == style.tint,
                                  onTap: () => cubit.setChatTint(tint),
                                  child: ColoredBox(
                                    color:
                                        context.palette.chatTints[tint]!.swatch,
                                  ),
                                ),
                            ],
                          ),
                          TenturaSectionHeader(
                            spacing: SectionSpacing.separated,
                            label: l10n.chatBackgroundPatternHeading,
                            helperText: chatPatternLabel(l10n, style.pattern),
                          ),
                          Wrap(
                            spacing: tt.iconTextGap,
                            runSpacing: tt.iconTextGap,
                            children: [
                              for (final pattern in TenturaChatPattern.values)
                                _Option(
                                  label: chatPatternLabel(l10n, pattern),
                                  selected: pattern == style.pattern,
                                  onTap: () => cubit.setChatPattern(pattern),
                                  child: TenturaChatBackground.sample(
                                    style: (tint: style.tint, pattern: pattern),
                                    child: const SizedBox.expand(),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Two real message bubbles on the chosen background.
class _Preview extends StatelessWidget {
  const _Preview({required this.style});

  final TenturaChatBackgroundStyle style;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final me = context.select<ProfileCubit, Profile>((c) => c.state.profile);
    final now = DateTime.now();
    RoomMessage message(Profile author, String body, int minute) => RoomMessage(
      id: 'chat-background-preview-$minute',
      beaconId: '',
      authorId: author.id,
      author: author,
      body: body,
      createdAt: DateTime(now.year, now.month, now.day, 18, minute),
    );
    return ExcludeSemantics(
      child: ExcludeFocus(
        child: IgnorePointer(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(TenturaRadii.card),
            child: TenturaChatBackground(
              style: style,
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: context.tt.sectionGap),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    RoomMessageTile(
                      message: message(
                        Profile(
                          id: 'chat-background-preview',
                          displayName: l10n.chatBackgroundPreviewName,
                        ),
                        l10n.chatBackgroundPreviewIncoming,
                        4,
                      ),
                      myProfile: me,
                    ),
                    RoomMessageTile(
                      message: message(
                        me,
                        l10n.chatBackgroundPreviewOutgoing,
                        6,
                      ),
                      myProfile: me,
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
}

/// A colour or a pattern; the choice is marked in a corner, clear of [child].
class _Option extends StatelessWidget {
  const _Option({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.child,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(TenturaRadii.thumbnail);
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: TenturaSwatchButton(
        label: label,
        selected: selected,
        onTap: onTap,
        dimension: tt.compactMediaSlotSize,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: selected ? scheme.primary : tt.outline,
              width: selected ? 3 : 1,
            ),
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: Stack(
              fit: StackFit.expand,
              children: [
                child,
                if (selected)
                  Align(
                    alignment: AlignmentDirectional.bottomEnd,
                    child: Padding(
                      padding: EdgeInsets.all(tt.tightGap),
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: scheme.primary,
                          shape: const CircleBorder(),
                        ),
                        child: Icon(
                          Icons.check,
                          size: tt.avatarTinySize,
                          color: scheme.onPrimary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
