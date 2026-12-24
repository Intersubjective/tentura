import 'dart:async';
import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_cropper_for_web/cropper_editor.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/code_unit_length_formatter.dart';
import 'package:tentura/ui/util/string_input_validator.dart';
import 'package:tentura/ui/util/tentura_id_input_formatter.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';

import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';

import '../bloc/profile_edit_cubit.dart';

@RoutePage()
class ProfileEditScreen extends StatefulWidget implements AutoRouteWrapper {
  const ProfileEditScreen({super.key});

  @override
  Widget wrappedRoute(BuildContext context) {
    final profileCubit = GetIt.I<ProfileCubit>();
    return BlocProvider(
      create: (_) => ProfileEditCubit(profile: profileCubit.state.profile),
      child: BlocListener<ProfileCubit, ProfileState>(
        bloc: profileCubit,
        listenWhen: (a, b) => a.profile != b.profile,
        listener: (context, state) =>
            context.read<ProfileEditCubit>().adoptProfile(state.profile),
        child: this,
      ),
    );
  }

  @override
  State<ProfileEditScreen> createState() => _ProfileEditScreenState();
}

class _ProfileEditScreenState extends State<ProfileEditScreen>
    with StringInputValidator {
  final _formKey = GlobalKey<FormState>();

  // Direct pop bypasses the dirty-close PopScope guard — see the comment on
  // [ProfileEditCubit.save] for why routing this through the shared
  // NavigateBack effect would still show the discard-changes dialog.
  Future<void> _save(ProfileEditCubit cubit) async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final saved = await cubit.save();
    if (saved && mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _requestClose(BuildContext context, {required bool isDirty}) {
    return TenturaSheetDismissGuard.requestClose(
      context,
      isDirty: isDirty,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final fieldPadding = EdgeInsets.all(tt.screenHPadding);
    final cubit = context.read<ProfileEditCubit>();
    final cropUiSettings = _avatarCropUiSettings(context, l10n);
    void uploadAvatar() {
      unawaited(cubit.uploadImage(cropUiSettings));
    }

    void cropAvatar() {
      unawaited(cubit.cropCurrentImage(cropUiSettings));
    }

    return BlocSelector<ProfileEditCubit, ProfileEditState, bool>(
      selector: (state) => state.hasChanges,
      builder: (context, hasChanges) {
        return PopScope(
          canPop: !hasChanges,
          onPopInvokedWithResult: (didPop, _) async {
            if (didPop) return;
            await _requestClose(context, isDirty: hasChanges);
          },
          // Fields are keyed on the baseline id so `initialValue` picks up a
          // profile adopted after a cold start.
          child: BlocSelector<ProfileEditCubit, ProfileEditState, String>(
            // The account placeholder and the fetched profile share an id, so
            // key on the editable content, not the id.
            selector: (state) => Object.hash(
              state.original.id,
              state.original.displayName,
              state.original.handle,
              state.original.description,
            ).toString(),
            builder: (context, originalId) => Form(
              key: _formKey,
              child: HomeRailFrame(
                selectedTab: HomeTab.me,
                child: Scaffold(
                  appBar: TenturaTopBar.of(
                    context,
                    title: Text(l10n.profileEditScreenTitle),
                    leading: IconButton(
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).backButtonTooltip,
                      icon: const Icon(Icons.arrow_back),
                      onPressed: () => unawaited(
                        _requestClose(context, isDirty: hasChanges),
                      ),
                    ),
                    actions: [
                      BlocSelector<
                        ProfileEditCubit,
                        ProfileEditState,
                        (bool, bool, bool)
                      >(
                        selector: (state) => (
                          state.hasChanges,
                          state.isLoading,
                          state.canSave,
                        ),
                        builder: (_, state) {
                          final (hasChanges, isLoading, canSave) = state;
                          return TextButton(
                            onPressed: hasChanges && canSave && !isLoading
                                ? () => _save(cubit)
                                : null,
                            child: Text(l10n.buttonSave),
                          );
                        },
                      ),
                    ],
                    progress:
                        BlocSelector<ProfileEditCubit, ProfileEditState, bool>(
                          selector: (state) => state.isLoading,
                          builder: TenturaTopBar.loadingBar,
                        ),
                  ),
                  resizeToAvoidBottomInset: false,
                  body: SafeArea(
                    child: TenturaContentColumn(
                      child: Column(
                        children: [
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              tt.screenHPadding,
                              tt.sectionGap,
                              tt.screenHPadding,
                              tt.rowGap,
                            ),
                            child:
                                BlocBuilder<ProfileEditCubit, ProfileEditState>(
                                  buildWhen: (p, c) =>
                                      p.image != c.image ||
                                      p.willDropImage != c.willDropImage ||
                                      p.isLoading != c.isLoading,
                                  builder: (_, state) {
                                    return Column(
                                      children: [
                                        if (state.hasNoImage ||
                                            state.willDropImage)
                                          SelfAwareAvatar.big(
                                            profile: state.willDropImage
                                                ? cubit.state.original.copyWith(
                                                    image: null,
                                                  )
                                                : cubit.state.original,
                                          )
                                        else
                                          SizedBox.square(
                                            dimension: tt.avatarBigSize,
                                            child: ClipOval(
                                              child: Image.memory(
                                                state.image!.imageBytes!,
                                                fit: BoxFit.cover,
                                              ),
                                            ),
                                          ),
                                        SizedBox(height: tt.rowGap),
                                        _ProfileAvatarActions(
                                          canRemove:
                                              state.canDropImage ||
                                              state.hasImage,
                                          canCrop:
                                              state.hasImage ||
                                              (state.canDropImage &&
                                                  state.hasNoImage &&
                                                  cubit
                                                      .state
                                                      .original
                                                      .hasAvatar),
                                          isLoading: state.isLoading,
                                          onRemove: cubit.clearImage,
                                          onCrop: cropAvatar,
                                          onUpload: uploadAvatar,
                                          uploadLabel: l10n.profilePhotoUpload,
                                          cropLabel: l10n.profilePhotoCrop,
                                          removeLabel: l10n.buttonRemove,
                                        ),
                                      ],
                                    );
                                  },
                                ),
                          ),

                          Padding(
                            padding: fieldPadding,
                            child: TextFormField(
                              autovalidateMode:
                                  AutovalidateMode.onUserInteraction,
                              decoration: tenturaFormFieldDecoration(
                                context,
                                labelText: l10n.labelDisplayName,
                                hintText: l10n.pleaseFillDisplayName,
                              ),
                              key: ValueKey('displayName-$originalId'),
                              initialValue: cubit.state.displayName,
                              maxLength: kTitleMaxLength,
                              // Code units, as the validator and the server
                              // count the name (#356, #603).
                              inputFormatters: const [
                                CodeUnitLengthLimitingTextInputFormatter(
                                  kTitleMaxLength,
                                ),
                              ],
                              buildCounter: tenturaCodeUnitCounter(
                                () => cubit.state.displayName,
                                render: tenturaCounterNearLimit,
                              ),
                              style: tenturaFormFieldTextStyle(context),
                              onChanged: cubit.setDisplayName,
                              onTapOutside: (_) =>
                                  FocusScope.of(context).unfocus(),
                              validator: (text) =>
                                  displayNameValidator(l10n, text),
                            ),
                          ),

                          Padding(
                            padding: fieldPadding,
                            child: TextFormField(
                              autovalidateMode: AutovalidateMode.onUnfocus,
                              decoration: tenturaFormFieldDecoration(
                                context,
                                labelText: l10n.labelUserHandle,
                                hintText: l10n.userHandleHint,
                                helperText: l10n.userHandleHelper,
                                prefixText: '@',
                              ),
                              key: ValueKey('handle-$originalId'),
                              initialValue: cubit.state.handle,
                              maxLength: kUserHandleMaxLength,
                              buildCounter: tenturaCounterNearLimit,
                              keyboardType: TextInputType.text,
                              inputFormatters: const [
                                UserHandleInputFormatter(),
                              ],
                              style: tenturaFormFieldTextStyle(context),
                              onChanged: cubit.setHandle,
                              onTapOutside: (_) =>
                                  FocusScope.of(context).unfocus(),
                              validator: (text) {
                                final t = (text ?? '').trim().toLowerCase();
                                if (t.isEmpty) return null;
                                if (!isValidUserHandleFormat(t)) {
                                  return l10n.userHandleInvalidFormat;
                                }
                                return null;
                              },
                            ),
                          ),

                          Expanded(
                            child: Padding(
                              padding: fieldPadding,
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final textStyle = tenturaFormFieldTextStyle(
                                    context,
                                  );
                                  final painter = TextPainter(
                                    text: TextSpan(text: 'A', style: textStyle),
                                    maxLines: 1,
                                    textDirection: TextDirection.ltr,
                                  )..layout();
                                  return TextFormField(
                                    maxLines: constraints.maxHeight > 0
                                        ? (constraints.maxHeight /
                                                  painter.height)
                                              .floor()
                                        : 1,
                                    minLines: 1,
                                    maxLength: kDescriptionMaxLength,
                                    keyboardType: TextInputType.multiline,
                                    key: ValueKey('description-$originalId'),
                                    initialValue: cubit.state.description,
                                    autovalidateMode:
                                        AutovalidateMode.onUnfocus,
                                    buildCounter: tenturaCounterNearLimit,
                                    decoration: tenturaFormFieldDecoration(
                                      context,
                                      labelText: l10n.labelDescription,
                                      helperText: l10n.profileDescriptionHelper,
                                      alignLabelWithHint: true,
                                    ),
                                    style: textStyle,
                                    onChanged: cubit.setDescription,
                                    onTapOutside: (_) =>
                                        FocusScope.of(context).unfocus(),
                                    validator: (text) =>
                                        descriptionValidator(l10n, text),
                                  );
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ProfileAvatarActions extends StatelessWidget {
  const _ProfileAvatarActions({
    required this.canRemove,
    required this.canCrop,
    required this.isLoading,
    required this.onRemove,
    required this.onCrop,
    required this.onUpload,
    required this.uploadLabel,
    required this.cropLabel,
    required this.removeLabel,
  });

  final bool canRemove;
  final bool canCrop;
  final bool isLoading;
  final VoidCallback onRemove;
  final VoidCallback onCrop;
  final VoidCallback onUpload;
  final String uploadLabel;
  final String cropLabel;
  final String removeLabel;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    // One row of equal-weight text actions with icons; three outlined
    // buttons of three widths wrapped unevenly with 2 dp between them.
    // Remove is destructive and says so in colour.
    final children = <Widget>[
      TextButton.icon(
        onPressed: isLoading ? null : onUpload,
        icon: const Icon(Icons.upload_outlined),
        label: Text(uploadLabel),
      ),
      if (canCrop)
        TextButton.icon(
          onPressed: isLoading ? null : onCrop,
          icon: const Icon(Icons.crop),
          label: Text(cropLabel),
        ),
      if (canRemove)
        TextButton.icon(
          onPressed: isLoading ? null : onRemove,
          style: TextButton.styleFrom(foregroundColor: tt.danger),
          icon: const Icon(Icons.delete_outline),
          label: Text(removeLabel),
        ),
    ];

    return Wrap(
      alignment: WrapAlignment.center,
      spacing: tt.rowGap,
      runSpacing: tt.tightGap,
      children: children,
    );
  }
}

/// Web cropper area: fits viewport so AppBar / tool chrome stay tappable.
int _avatarCropperWebSide(BuildContext context) {
  final mq = MediaQuery.sizeOf(context);
  const padding = 24.0;
  final topChrome = MediaQuery.paddingOf(context).top + kToolbarHeight;
  // Tool bar only (footer commit removed; LayoutBuilder caps further).
  const bottomChrome = 100.0;
  final bottom = MediaQuery.paddingOf(context).bottom + bottomChrome;
  final maxByHeight = (mq.height - topChrome - bottom).floor();
  final maxByWidth = (mq.width - 2 * padding).floor();
  return min(maxByHeight, maxByWidth).clamp(200, 500);
}

List<PlatformUiSettings> _avatarCropUiSettings(
  BuildContext context,
  L10n l10n,
) {
  final webSide = _avatarCropperWebSide(context);
  return [
    AndroidUiSettings(
      toolbarTitle: l10n.titleCropAvatar,
      cropStyle: CropStyle.circle,
      lockAspectRatio: true,
      initAspectRatio: CropAspectRatioPreset.square,
      aspectRatioPresets: const [CropAspectRatioPreset.square],
    ),
    IOSUiSettings(
      title: l10n.titleCropAvatar,
      cropStyle: CropStyle.circle,
      aspectRatioLockEnabled: true,
      aspectRatioPickerButtonHidden: true,
      resetAspectRatioEnabled: false,
      aspectRatioPresets: const [CropAspectRatioPreset.square],
      doneButtonTitle: l10n.buttonSave,
      cancelButtonTitle: l10n.buttonCancel,
    ),
    WebUiSettings(
      context: context,
      presentStyle: WebPresentStyle.page,
      size: CropperSize(width: webSide, height: webSide),
      viewwMode: WebViewMode.mode_1,
      dragMode: WebDragMode.move,
      checkCrossOrigin: false,
      translations: CropperWebTranslations(
        title: l10n.titleCropAvatar,
        rotateLeftTooltip: l10n.cropRotateLeftTooltip,
        rotateRightTooltip: l10n.cropRotateRightTooltip,
        cancelButton: l10n.buttonCancel,
        cropButton: l10n.buttonSave,
        zoomLabel: l10n.cropZoomLabel,
        cropErrorMessage: l10n.cropSaveError,
      ),
    ),
  ];
}
