/**
 * A refusal on permissions — SQLSTATE 42501, «FORBIDDEN: <code>», or row-level security — is the ONLY error an
 * optional read may hide. A fault (network, server error, a function the server does not have) must surface to the
 * grant-holder instead of silently dropping the feature. Mirrors the rpc layer's own permission check in lib/api.
 */
export function isPermissionRefusal(e: unknown): boolean {
  const code = (e as { code?: unknown } | null)?.code;
  const msg = e instanceof Error ? e.message : String(e);
  return code === "42501" || /FORBIDDEN|permission denied|row-level security/i.test(msg);
}
