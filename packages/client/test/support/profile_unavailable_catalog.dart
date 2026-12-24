import 'dart:convert';
import 'dart:io';

// Both profile and forward-to-person links describe the same missing identity.
const profileUnavailableTitleKey = 'profileUnavailableTitle';
const profileUnavailableBodyKey = 'profileUnavailableBody';

Map<String, dynamic> readProfileUnavailableCatalog(String language) =>
    jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
        as Map<String, dynamic>;
