import 'package:flutter/material.dart';

import '../screen/friends_screen.dart' show PeopleListPaneState;

/// The same interactive People list beside the hint and a selected profile.
/// Its single-column variant keeps the phone toolbar and search toggle.
class PeopleListPane extends StatefulWidget {
  const PeopleListPane({this.initialTab, super.key}) : split = true;
  const PeopleListPane.singleColumn({this.initialTab, super.key})
    : split = false;

  final String? initialTab;
  final bool split;

  @override
  State<PeopleListPane> createState() => PeopleListPaneState();
}
