import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'package:tentura/ui/l10n/l10n.dart';

// Read through lookupL10n so the contract checks the generated copy the app
// actually ships.
enum RequestCardCopy {
  requestQuestionsAudience,
  requestQuestionsEmptyTitle,
  requestQuestionsEmptyBody,
  requestChildRequestsNone,
  requestChildRequestsCreate;

  String _generated(L10n l10n) => switch (this) {
    requestQuestionsAudience => l10n.requestQuestionsAudience,
    requestQuestionsEmptyTitle => l10n.requestQuestionsEmptyTitle,
    requestQuestionsEmptyBody => l10n.requestQuestionsEmptyBody,
    requestChildRequestsNone => l10n.requestChildRequestsNone,
    requestChildRequestsCreate => l10n.requestChildRequestsCreate,
  };

  String text(Locale locale) => _generated(lookupL10n(locale));
}

Map<String, dynamic> requestCardArb(Locale locale) =>
    jsonDecode(File('l10n/app_${locale.languageCode}.arb').readAsStringSync())
        as Map<String, dynamic>;
