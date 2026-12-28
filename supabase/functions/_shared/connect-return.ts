/**
 * Where Stripe's setup page sends the organizer: back to the app when they are
 * done, or back with ?refresh=1 when the link expired or was already used. Only
 * the app can ask for a new link, since that needs the organizer's own session.
 */
export function connectReturnUrls(): { return_url: string; refresh_url: string } {
  const done =
    Deno.env.get('STRIPE_CONNECT_RETURN_URL') ?? 'https://rallia.app/stripe-connect-return';
  const again = new URL(done);
  again.searchParams.set('refresh', '1');
  return { return_url: done, refresh_url: again.toString() };
}
