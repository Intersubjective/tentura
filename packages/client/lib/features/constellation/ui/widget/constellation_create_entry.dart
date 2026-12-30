import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/contacts/ui/widget/contact_import_sheet.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_create_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import '../bloc/constellation_composer_cubit.dart';
import '../bloc/constellation_cubit.dart';

/// The composer of this subtree, or null where none is provided.
ConstellationComposerCubit? maybeConstellationComposer(BuildContext context) {
  try {
    return context.read<ConstellationComposerCubit>();
  } on ProviderNotFoundException {
    return null;
  }
}

enum ConstellationCreateAction { request, post, person }

List<PopupMenuEntry<ConstellationCreateAction>> constellationCreateMenuItems(
  L10n l10n, {
  required bool phantomsEnabled,
  bool fromCanvas = false,
}) {
  const request = ConstellationCreateAction.request;
  const post = ConstellationCreateAction.post;
  const person = ConstellationCreateAction.person;
  final actions = [
    if (fromCanvas && kPostsEnabled) post,
    request,
    if (!fromCanvas && kPostsEnabled) post,
    if (phantomsEnabled) person,
  ];
  return [
    for (final (index, action) in actions.indexed)
      _CreateMenuItem(
        key: switch (action) {
          request => const Key('constellation.canvas.create_menu.request'),
          post => const Key('constellation.canvas.create_menu.post'),
          person => null,
        },
        value: action,
        autofocus: index == 0,
        child: Text(switch (action) {
          request => fromCanvas ? l10n.postCreateMenuRequest : l10n.newBeacon,
          post => fromCanvas ? l10n.postCreateMenuPost : l10n.postsTabNewPost,
          person =>
            fromCanvas ? l10n.personCreateCanvasAction : l10n.personCreateEntry,
        }),
      ),
  ];
}

/// Extends Material's PopupMenuItem so both Field triggers keep the existing
/// popup route, pointer placement, and menu-item semantics. The app maps
/// arrows to scrolling on web, so the items supply their own arrow traversal.
class _CreateMenuItem extends PopupMenuItem<ConstellationCreateAction> {
  const _CreateMenuItem({
    required super.value,
    required super.child,
    required this.autofocus,
    super.key,
  });

  final bool autofocus;

  @override
  PopupMenuItemState<ConstellationCreateAction, _CreateMenuItem>
  createState() => _CreateMenuItemState();
}

class _CreateMenuItemState
    extends PopupMenuItemState<ConstellationCreateAction, _CreateMenuItem> {
  @override
  Widget? buildChild() {
    final child = super.buildChild();
    if (child == null || !widget.autofocus) return child;
    return Builder(
      builder: (context) {
        // This context is inside the item's InkWell focus target. Focus the
        // actual item rather than introducing a second tab stop.
        FocusScope.of(context).autofocus(Focus.of(context));
        return child;
      },
    );
  }

  @override
  Widget buildSemantics({required Widget child}) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.arrowDown): NextFocusIntent(),
      SingleActivator(LogicalKeyboardKey.arrowUp): PreviousFocusIntent(),
    },
    child: super.buildSemantics(child: child),
  );
}

Offset? _viewportCentre(ConstellationCubit cubit) {
  final controller = cubit.graphController;
  final size = controller.viewportSize;
  return size == null
      ? null
      : controller.viewportLocalToScene(size.center(Offset.zero));
}

Future<void> startConstellationCreate(
  BuildContext context, {
  required ConstellationCreateAction action,
  required ConstellationCubit cubit,
  required ConstellationComposerCubit composer,
  Offset? scenePosition,
}) async {
  switch (action) {
    case ConstellationCreateAction.request:
    case ConstellationCreateAction.post:
      final isRequest = action == ConstellationCreateAction.request;
      if (scenePosition == null &&
          cubit.state.viewMode == ConstellationViewMode.overview) {
        final navigator = GetIt.I<AppNavigator>();
        await (isRequest ? navigator.createBeacon() : navigator.createPost());
      } else if ((scenePosition ?? _viewportCentre(cubit)) case final point?) {
        composer.start(isRequest ? BeaconKind.request : BeaconKind.post, point);
      }
    case ConstellationCreateAction.person:
      await showConstellationAddPerson(
        context,
        cubit: cubit,
        scenePosition: scenePosition,
      );
  }
}

Future<void> showConstellationAddPerson(
  BuildContext context, {
  required ConstellationCubit cubit,
  Offset? scenePosition,
  String? initialName,
}) async {
  final point = scenePosition ?? _viewportCentre(cubit);
  final preferred = point == null
      ? constellationCanvasCentrePoint()
      : (x: point.dx, y: point.dy);
  final position = constellationPointToV1Anchor(
    scenePosition == null ? cubit.newPersonPositionNear(preferred) : preferred,
  );
  if (!ConstellationAnchorPosition.isFiniteV1Axis(position.xUnits) ||
      !ConstellationAnchorPosition.isFiniteV1Axis(position.yUnits)) {
    showSnackBar(context, text: L10n.of(context)!.personCreateOutsideField);
    return;
  }
  await showAddPerson(
    context,
    position: position,
    initialName: initialName,
    onPersonCreated: cubit.markSessionNewOnField,
    onSaved: cubit.refreshAfterPhantomWrite,
    onImportContacts: (context) => showContactImportSheet(
      context,
      accountId: cubit.viewerId,
      activePersonIds: () =>
          cubit.state.field?.phantoms.map((person) => person.id),
      namesOnMap: () => [
        for (final person in cubit.fieldPeople)
          if (!person.isViewer)
            cubit.profileForPersonId(person.id)?.shownName ?? person.name,
        ...?cubit.state.field?.phantoms.map((person) => person.displayName),
      ],
      onImported: cubit.refreshAfterPhantomWrite,
    ),
  );
}

/// Opens the contextual create menu at the canvas pointer.
Future<void> showConstellationCreateMenu(
  BuildContext context, {
  required ConstellationCubit cubit,
  required ConstellationComposerCubit composer,
  required Offset globalPosition,
  required Offset scenePosition,
}) async {
  final action = await showPointerPopupMenu<ConstellationCreateAction>(
    context: context,
    globalPosition: globalPosition,
    items: constellationCreateMenuItems(
      L10n.of(context)!,
      phantomsEnabled: cubit.phantomsEnabled,
      fromCanvas: true,
    ),
    popUpAnimationStyle: AnimationStyle.noAnimation,
  );
  if (action != null && context.mounted) {
    await startConstellationCreate(
      context,
      action: action,
      cubit: cubit,
      composer: composer,
      scenePosition: scenePosition,
    );
  }
}
