/** The admin role behind a session token, or null when the token is not valid. */
export type AdminRoleLookup = (token: string) => Promise<{ role: string | null } | null>;

/**
 * Refuses a request unless its x-admin-token header holds the session of an
 * admin with one of `roles`. Returns null when the request may go on.
 */
export async function refuseUnlessAdmin(
  req: Request,
  roles: readonly string[],
  lookup: AdminRoleLookup
): Promise<Response | null> {
  const token = req.headers.get('x-admin-token')?.trim();
  const session = token ? await lookup(token) : null;
  if (!session) return new Response('Unauthorized', { status: 401 });
  if (!session.role || !roles.includes(session.role)) {
    return new Response('Forbidden', { status: 403 });
  }
  return null;
}
