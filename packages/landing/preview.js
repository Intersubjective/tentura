// Talks to the Dart server preview endpoint on the same origin:
//   GET /api/v2/invite/:code/preview  (extractJwtOrSessionClaims)
// Response shape (see invite_preview_result.dart):
//   { inviter:{id,displayName,image}, codeStatus, callerStatus,
//     beacon?:{id,title,snippet,description}, suggestedAction }

import { INVITE_CODE_PATTERN, normalizeInviteCode } from './invite_entry.js';
import { fetchLandingRead } from './onboarding.js';

/// Invite URLs: `/invite/:code` on the landing host.
export function parseInviteCode() {
  const m = location.pathname.match(/^\/invite\/([^/]+)/);
  if (!m) {
    const query = new URLSearchParams(location.search);
    const code = query.get('code') ?? '';
    return query.get('signed_in') === '1' && INVITE_CODE_PATTERN.test(code) ? code : '';
  }
  try {
    return normalizeInviteCode(decodeURIComponent(m[1]));
  } catch {
    return '';
  }
}

/** Raw path segment before normalization (for trailing-dash hints). */
export function parseInviteCodeRaw() {
  const m = location.pathname.match(/^\/invite\/([^/]+)/);
  if (!m) return '';
  try {
    return decodeURIComponent(m[1]).trim();
  } catch {
    return '';
  }
}

export function requestContextQuery(requestId) {
  return requestId ? `?${new URLSearchParams({ r: requestId })}` : '';
}

export async function fetchPreview(code, requestId) {
  const res = await fetchLandingRead(
    `/api/v2/invite/${encodeURIComponent(code)}/preview${requestContextQuery(requestId)}`,
    requestId ? { 'X-Tentura-Invite-Opening': '1' } : undefined,
  );
  if (!res.ok) throw new Error(`preview request failed: ${res.status}`);
  return res.json();
}
