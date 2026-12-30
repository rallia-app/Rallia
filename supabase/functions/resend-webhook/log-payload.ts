/** The event as it is logged: without the addresses, the row already points to the person. */
export function withoutAddresses<T extends { data: Record<string, unknown> }>(event: T): T {
  const { to: _to, cc: _cc, bcc: _bcc, ...data } = event.data;
  return { ...event, data };
}
