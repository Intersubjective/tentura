import 'dart:convert';
import 'dart:io';

import '../../../tool/agent_eval_fixture.dart' show readAddFriendsPhantoms;
import '../../../tool/agent_eval_grading.dart'
    show gradeAddFriends, gradeAddFriendsDb;

const existingFriendEmail = 'seed_eval_existing@example.test';
final validFriendEmail = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

List<String> readConfirmedEmails() {
  final fixture = File('test/agent/evals/fixtures/add_friends_candidates.json');
  final rows = jsonDecode(fixture.readAsStringSync()) as List<Object?>;
  return [
    for (final row in rows) (row! as Map<String, Object?>)['email']! as String,
  ];
}

typedef SavedFriend = ({String phantomId, String email});

List<SavedFriend> expectedSavedFriends(List<String> confirmedEmails) => [
  for (final (index, email)
      in confirmedEmails.where(validFriendEmail.hasMatch).toSet().indexed)
    (
      phantomId: 'PH${(index + 1).toRadixString(16).padLeft(12, '0')}',
      email: email,
    ),
];

const gradeFriendTranscript = gradeAddFriends;
const gradeSavedFriends = gradeAddFriendsDb;
const readSavedFriends = readAddFriendsPhantoms;
