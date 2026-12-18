import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../bloc/constellation_cubit.dart';

const _kFieldPreviewPinnedFooterMinHeight = 168.0;

/// Shared Post and Request preview surface. Unlike [TenturaSheetHeader] or
/// [showTenturaAdaptiveSheet], this lays out an in-Field body and footer that
/// can scroll independently when the peek height allows.
class ConstellationPreviewSheetFrame extends StatelessWidget {
  const ConstellationPreviewSheetFrame({
    required this.surfaceKey,
    required this.body,
    required this.footer,
    super.key,
  });

  final Key surfaceKey;
  final Widget body;
  final Widget footer;

  static Widget authorAvatar(BuildContext context, String id, String name) {
    final field = context.read<ConstellationCubit>();
    final isSelf = id == field.viewerId;
    return TenturaAvatar.small(
      profile:
          field.profileForPersonId(id) ?? Profile(id: id, displayName: name),
      isSelf: isSelf,
      onTap: isSelf ? null : () => GetIt.I<AppNavigator>().openProfile(id),
    );
  }

  static Widget thumbnail(BuildContext context, ImageEntity image) {
    final tt = context.tt;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: SizedBox.square(
        dimension: tt.thumbnailSize,
        child: TenturaPhoto.network(
          url: Beacon.empty.urlForImage(image),
          radius: TenturaRadii.thumbnail,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return Material(
      key: surfaceKey,
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      elevation: 4,
      borderRadius: BorderRadius.circular(tt.cardRadius),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: tt.cardPadding,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final pinFooter =
                constraints.maxHeight.isFinite &&
                constraints.maxHeight >= _kFieldPreviewPinnedFooterMinHeight;
            if (!constraints.maxHeight.isFinite) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SingleChildScrollView(child: body),
                  SizedBox(height: tt.rowGap),
                  footer,
                ],
              );
            }
            if (!pinFooter) {
              return SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    body,
                    SizedBox(height: tt.rowGap),
                    footer,
                  ],
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: SingleChildScrollView(child: body)),
                SizedBox(height: tt.rowGap),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight / 2,
                  ),
                  child: SingleChildScrollView(child: footer),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
