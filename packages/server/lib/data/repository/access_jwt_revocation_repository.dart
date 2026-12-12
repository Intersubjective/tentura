import 'package:clock/clock.dart';

import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/env.dart';

import '../database/tentura_db.dart';

final class AccessJwtRevocationRepository {
  AccessJwtRevocationRepository(this._db, Env env)
    : _ttl = env.authRevocationCacheTtl;

  static const _cacheCapacity = 4096;

  final TenturaDb _db;
  final Duration _ttl;
  final _cache =
      <
        ({String accountId, String sessionId, String credentialId}),
        ({bool active, DateTime until})
      >{};

  Future<bool> isActive(JwtEntity jwt) async {
    final key = (
      accountId: jwt.sub,
      sessionId: jwt.sessionId,
      credentialId: jwt.credentialId,
    );
    final startedAt = clock.now();
    final cached = _cache[key];
    if (cached != null && startedAt.isBefore(cached.until)) {
      return cached.active;
    }

    DateTime? sessionExpiresAt;
    var active = true;
    if (jwt.sessionId.isNotEmpty) {
      sessionExpiresAt = await _sessionExpiration(jwt);
      active = sessionExpiresAt != null && startedAt.isBefore(sessionExpiresAt);
    }
    if (active && jwt.credentialId.isNotEmpty) {
      active = await _db.managers.accountCredentials
          .filter((row) => row.id(jwt.credentialId) & row.accountId.id(jwt.sub))
          .exists();
    }
    final checkedAt = clock.now();
    var until = startedAt.add(_ttl);
    if (active && sessionExpiresAt != null) {
      active = checkedAt.isBefore(sessionExpiresAt);
      if (sessionExpiresAt.isBefore(until)) until = sessionExpiresAt;
    }
    if (checkedAt.isBefore(until)) {
      _cache.remove(key);
      if (_cache.length == _cacheCapacity) _cache.remove(_cache.keys.first);
      _cache[key] = (active: active, until: until);
    }
    return active;
  }

  Future<DateTime?> _sessionExpiration(JwtEntity jwt) async {
    final sessions = _db.accountSessions;
    final query = _db.selectOnly(sessions)
      ..addColumns([sessions.expiresAt])
      ..where(
        sessions.id.equals(jwt.sessionId) &
            sessions.accountId.equals(jwt.sub) &
            sessions.revokedAt.isNull(),
      );
    return (await query.getSingleOrNull())?.read(sessions.expiresAt)?.dateTime;
  }
}
