import 'package:injectable/injectable.dart';
import 'package:tentura_root/consts.dart' show kIdLength;

import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/entity/complaint_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/complaint_repository_port.dart';

import '../database/tentura_db.dart';
import 'shared_phantom_sql.dart';

@Injectable(
  as: ComplaintRepositoryPort,
  env: [
    Environment.dev,
    Environment.prod,
  ],
  order: 1,
)
class ComplaintRepository implements ComplaintRepositoryPort {
  const ComplaintRepository(this._database);

  final TenturaDb _database;

  @override
  Future<void> create(ComplaintEntity complaint) async {
    // Authorize and insert against the same snapshot. A visible duplicate
    // remains a success even though ON CONFLICT inserts no row.
    final rows = await _database.customWriteReturning(
      r'''
WITH target AS (
  SELECT CASE WHEN $4::boolean THEN EXISTS (
    SELECT 1 FROM public.phantom p
    WHERE p.id = $2 AND
'''
      '${visibleSharedPhantomPredicateSql()}'
      r'''
  ) ELSE true END AS visible
), written AS (
  INSERT INTO public.complaint (user_id, id, email, details, type)
  SELECT $1, $2, $5, $6, $7 FROM target WHERE visible
  ON CONFLICT (id, user_id) DO NOTHING
)
SELECT visible FROM target
''',
      variables: [
        Variable.withString(complaint.userId),
        Variable.withString(complaint.id),
        Variable.withString(kConstellationContext),
        Variable.withBool(complaint.id.length > kIdLength),
        Variable.withString(complaint.email),
        Variable.withString(complaint.details),
        Variable.withInt(complaint.type.index),
      ],
    );
    if (!rows.single.read<bool>('visible')) {
      throw const IdNotFoundException();
    }
  }
}
