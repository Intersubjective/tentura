/// Post availability for beacon alias `b` at the start of this statement.
/// The Post may have reached its deadline even while its status is still open.
const postIsOpenSql = '(b.status = 0 AND b.expires_at > statement_timestamp())';

/// Requests do not follow the Post lifecycle. Uses beacon alias `b`.
const postUnavailableSql = '(b.kind = 1 AND $postIsOpenSql IS NOT TRUE)';
