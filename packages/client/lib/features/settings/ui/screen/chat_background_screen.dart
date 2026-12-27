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
                                  style: (
                                    tint: tint,
                                    pattern: TenturaChatPattern.none,
                                  ),
                                  selected: tint == style.tint,
                                  onTap: () => cubit.setChatTint(tint),
                                ),
                            ],
                          ),
                          TenturaSectionHeader(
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
                                  style: (tint: style.tint, pattern: pattern),
                                  selected: pattern == style.pattern,
                                  onTap: () => cubit.setChatPattern(pattern),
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

/// A sample of the background itself.
class _Option extends StatelessWidget {
  const _Option({
    required this.label,
    required this.style,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final TenturaChatBackgroundStyle style;
  final bool selected;
  final VoidCallback onTap;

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
            child: TenturaChatBackground(
              style: style,
              child: Center(
                child: selected
                    ? Icon(
                        Icons.check,
                        size: tt.iconSize,
                        color: scheme.primary,
                      )
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
