import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';

import '../exception.dart';
import '../port/email_discoverability_port.dart';
import '../util/email_auth_util.dart';

const kContactCheckBatchLimit = 100;

enum ContactCheckStatus { onTentura, notFound, unknown }

typedef ContactCheckResult = ({String email, ContactCheckStatus result});

@lazySingleton
final class ContactCheckCase {
  const ContactCheckCase(this._checks, this._logger);

  final EmailDiscoverabilityPort _checks;
  final Logger _logger;

  Future<bool> checkEmail(String callerId, String value) async {
    final answer = await _checks.checkEmail(
      callerId,
      normalizeAuthEmail(value),
    );
    if (answer == null) throw const RateLimitedException();
    if (answer.reachedDailyLimit) logDailyLimit(callerId);
    return answer.alreadyOnTentura;
  }

  Future<ContactCheckAnswer?> checkImportedEmail(
    String callerId,
    String email,
  ) => _checks.checkEmail(callerId, email, useCache: true);

  Future<List<ContactCheckResult>> checkEmailsBatch(
    String callerId,
    List<String> emails,
  ) async {
    if (emails.length > kContactCheckBatchLimit) {
      throw const FormatException('Too many emails in one contact check');
    }
    final normalized = emails.map(normalizeAuthEmail).toList();
    final valid = normalized.where(isValidAuthEmailFormat).toSet();
    final batch = await _checks.checkEmailsBatch(callerId, valid);
    if (batch.reachedDailyLimit) logDailyLimit(callerId);
    return [
      for (final (index, email) in emails.indexed)
        (
          email: email,
          result: switch (batch.answers[normalized[index]]) {
            true => ContactCheckStatus.onTentura,
            false => ContactCheckStatus.notFound,
            null => ContactCheckStatus.unknown,
          },
        ),
    ];
  }

  Future<bool> hasVisibleEmailMatch(
    String callerId,
    List<String> normalizedEmails,
  ) => _checks.hasVisibleEmailMatch(callerId, normalizedEmails);

  /// Called after the transaction that used the last check commits.
  void logDailyLimit(String callerId) =>
      _logger.warning('contact_check_daily_limit_reached user_id=$callerId');
}
