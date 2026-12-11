import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/profile.dart';

void main() {
  test('shown name preserves the contact alias and then the display name', () {
    const contact = Profile(contactName: 'Алиса', displayName: 'Alice');
    const member = Profile(displayName: 'Борис');

    expect(contact.shownNameOr('x'), 'Алиса');
    expect(member.shownNameOr('x'), 'Борис');
  });

  test('shown name uses the fallback for whitespace and missing names', () {
    expect(const Profile(contactName: '   ').shownNameOr('x'), 'x');
    expect(const Profile().shownNameOr('x'), 'x');
  });
}
