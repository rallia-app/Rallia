/** Expo's answer for one message. */
export interface PushTicket {
  status: 'ok' | 'error';
  id?: string;
  message?: string;
  details?: { error?: string };
}

/** Expo answers a single message with one ticket and a list with a list. */
export function readTickets(answer: { data?: PushTicket | PushTicket[] } | null): PushTicket[] {
  const data = answer?.data;
  if (!data) return [];
  return Array.isArray(data) ? data : [data];
}

/**
 * The phone will never get a push again: the app is gone from it. Any other
 * error is about the message or our own credentials, not about the phone.
 */
export function isPhoneGone(ticket: PushTicket): boolean {
  return ticket.status === 'error' && ticket.details?.error === 'DeviceNotRegistered';
}
