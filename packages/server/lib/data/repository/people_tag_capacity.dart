import 'package:postgres/postgres.dart' show Type, TypedValue;
import 'package:tentura_server/consts/people_tag_consts.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';

import '../database/tentura_db.dart';

const activePhantomTagMembersSql = r'''
SELECT m.tag_id, m.phantom_id, m.source
  FROM public.phantom_tag_member m
  JOIN public.phantom p ON p.id = m.phantom_id AND p.owner_id = m.owner_id
 WHERE m.owner_id = $1 AND p.merged_at IS NULL
''';

const personTagCapacityMembersSql =
    '''
SELECT tag_id FROM public.person_tag_member WHERE owner_id = \$1
UNION ALL
SELECT tag_id FROM ($activePhantomTagMembersSql) p
''';

/// Check after the membership write, inside the owner graph transaction.
Future<void> requirePersonTagCapacity(
  TenturaDb db,
  String ownerId,
  Iterable<String> tagIds,
) async {
  if (tagIds.isEmpty) return;
  final over = await db
      .customSelect(
        '''
SELECT 1 FROM ($personTagCapacityMembersSql) members
 WHERE tag_id = ANY(\$2::text[])
 GROUP BY tag_id HAVING count(*) > \$3
''',
        variables: [
          Variable.withString(ownerId),
          Variable(TypedValue(Type.textArray, tagIds.toList())),
          Variable.withInt(kPersonTagMaxMembers),
        ],
      )
      .get();
  if (over.isNotEmpty) {
    throw PeopleTagsException(
      peopleTagsCode: PeopleTagsExceptionCode.memberLimitReached,
    );
  }
}
