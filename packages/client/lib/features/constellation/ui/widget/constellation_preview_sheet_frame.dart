import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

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
                Flexible(
                  child: SingleChildScrollView(
                    child: footer,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
