import 'package:flutter/material.dart';

import '../screen/friends_screen.dart' show PeopleListPaneState;

/// The interactive People list beside a selected profile.
/// Its single-column variant keeps the phone toolbar and search toggle; with
/// filters, the title, search and tabs stand left of the list instead.
class PeopleListPane extends StatefulWidget {
  const PeopleListPane({this.initialTab, super.key})
    : split = true,
      hasFilterPane = false;
  const PeopleListPane.singleColumn({
    this.initialTab,
    this.hasFilterPane = false,
    super.key,
  }) : split = false;

  final String? initialTab;
  final bool split;

  /// Whether the window has room for the filters beside the single column.
  final bool hasFilterPane;

  @override
  State<PeopleListPane> createState() => PeopleListPaneState();
}
