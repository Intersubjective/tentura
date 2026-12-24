import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom_import.dart';
import 'package:tentura_root/consts.dart';

import '../../domain/entity/imported_contact.dart';
import '../../domain/use_case/contact_import_case.dart';

part 'contact_import_cubit.freezed.dart';

enum ContactImportStatus { ready, importing, retry }

@freezed
abstract class ContactImportRow with _$ContactImportRow {
  const factory ContactImportRow({
    required ImportedContact source,
    required String name,
    @Default(false) bool selected,
    PhantomImportOutcome? outcome,
  }) = _ContactImportRow;

  const ContactImportRow._();

  static String foldName(String name) => name.trim().toLowerCase();

  bool get needsEditor => source.name.runes.length < kTitleMinLength;
  bool get created => outcome is PhantomImportCreated;

  String get importName => String.fromCharCodes(
    name.trim().runes.take(kTitleMaxLength),
  ).trimRight();
  bool get hasValidName => importName.runes.length >= kTitleMinLength;

  bool matches(String query) =>
      foldName(name).contains(query) ||
      source.emails.any((email) => foldName(email).contains(query));
}

@freezed
abstract class ContactImportState with _$ContactImportState {
  const factory ContactImportState({
    required List<ContactImportRow> rows,
    @Default(ContactImportStatus.ready) ContactImportStatus status,
    @Default(true) bool usePhoto,
    @Default(false) bool keepContacts,
    @Default('') String query,
    int? activePhantomCap,
  }) = _ContactImportState;

  const ContactImportState._();

  bool get hasPhotos => rows.any((row) => row.source.photoBytes != null);
  bool get busy => status == ContactImportStatus.importing;
  bool get canEdit => status == ContactImportStatus.ready;
  bool get canChangePhoto => canEdit && hasPhotos;
  bool get showFailure =>
      status == ContactImportStatus.retry ||
      (canEdit && rows.any((row) => row.outcome is PhantomImportRetryable));
  bool get canSubmit {
    if (busy) return false;
    final selected = rows.where((row) => row.selected);
    return selected.isNotEmpty && selected.every((row) => row.hasValidName);
  }
}

final class ContactImportCubit extends Cubit<ContactImportState> {
  ContactImportCubit(
    this._import,
    List<ImportedContact> contacts, {
    Iterable<String> namesOnMap = const [],
  }) : _namesOnMap = namesOnMap.map(ContactImportRow.foldName).toSet(),
       super(
         ContactImportState(
           rows: [
             for (final contact in contacts)
               ContactImportRow(source: contact, name: contact.name),
           ],
         ),
       );

  final ContactImportCase _import;
  final Set<String> _namesOnMap;

  // The server matches contacts with email by address. A name match alone
  // must not prevent sending a namesake for that check.
  bool isOnMap(ContactImportRow row) =>
      row.created ||
      (row.source.emails.isEmpty &&
          _namesOnMap.contains(ContactImportRow.foldName(row.name)));

  Future<void> loadLimits() async {
    try {
      final cap = await _import.activePhantomCap();
      if (!isClosed) emit(state.copyWith(activePhantomCap: cap));
    } on Exception {
      // The server still enforces the cap when submitting an import.
    }
  }

  void search(String query) =>
      emit(state.copyWith(query: ContactImportRow.foldName(query)));

  void setUsePhoto(bool value) {
    if (state.canChangePhoto) emit(state.copyWith(usePhoto: value));
  }

  void setKeepContacts(bool value) {
    if (state.canEdit) emit(state.copyWith(keepContacts: value));
  }

  void select(int index, {required bool selected}) {
    final row = state.rows[index];
    if (!isOnMap(row)) _update(index, row.copyWith(selected: selected));
  }

  void rename(int index, String name) =>
      _update(index, state.rows[index].copyWith(name: name, outcome: null));

  void _update(int index, ContactImportRow row) {
    if (!state.canEdit || state.rows[index].created) return;
    final rows = [...state.rows];
    rows[index] = isOnMap(row) ? row.copyWith(selected: false) : row;
    emit(state.copyWith(rows: rows));
  }

  Future<bool> submit() async {
    if (!state.canSubmit) return false;
    final selected = [
      for (final (index, row) in state.rows.indexed)
        if (row.selected) index,
    ];
    final entries = [
      for (final index in selected)
        (
          contact: (
            name: state.rows[index].importName,
            emails: state.rows[index].source.emails,
            phones: state.rows[index].source.phones,
          ),
          photo: state.usePhoto ? state.rows[index].source.photoBytes : null,
        ),
    ];
    emit(state.copyWith(status: ContactImportStatus.importing));
    try {
      final outcomes = await _import.run(
        entries,
        keepContacts: state.keepContacts,
      );
      if (!isClosed) {
        final rows = [...state.rows];
        for (final outcome in outcomes) {
          final index = selected[outcome.rowIndex];
          rows[index] = rows[index].copyWith(
            outcome: outcome,
            selected: outcome is PhantomImportRetryable,
          );
        }
        emit(state.copyWith(rows: rows, status: ContactImportStatus.ready));
      }
      return outcomes.any((outcome) => outcome is PhantomImportCreated);
    } on Exception {
      if (!isClosed) emit(state.copyWith(status: ContactImportStatus.retry));
      return false;
    }
  }
}
