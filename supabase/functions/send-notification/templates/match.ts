/**
 * Match Email Template Rendering
 * Pure rendering functions — no SDK dependencies.
 * Used by both the email handler (send-notification) and the email-preview function.
 */

import { CALENDAR_TYPES, type GameTimes } from '../game-times.ts';
import type { NotificationRecord } from '../types.ts';
import {
  wrapInLayout,
  renderCtaButton,
  renderSecondaryButton,
  renderDetailCard,
  renderDividerAndDisclaimer,
  renderStatusBadge,
  escapeHtml,
  EMAIL_TOKENS,
} from '../../_shared/email-layout.ts';
import { t } from '../../_shared/email-translations.ts';

const GOOGLE_MAPS_API_KEY = Deno.env.get('GOOGLE_MAPS_API_KEY');
const SUPABASE_URL = Deno.env.get('SUPABASE_URL') || '';

/** Known sport icons available as hosted SVGs */
const SPORT_ICONS = new Set(['tennis', 'pickleball']);

/**
 * CTA link for a destination that exists only in the app. None of these screens
 * has a web page, so a universal link would 404 — the /api/go bouncer opens the
 * rallia:// deep link on mobile (store fallback) and the website on desktop.
 * `target` is an /api/go `?to=` key, not a screen path: the bouncer owns the
 * target -> path map so the two sides can move independently.
 */
function toGoLink(
  target: string,
  id: string | undefined,
  siteUrl: string | undefined,
  locale: string,
  src: string
): string {
  if (!siteUrl) return id ? `rallia://${target}/${id}` : `rallia://${target}`;
  const params = new URLSearchParams({ to: target, locale, src });
  if (id) params.set('id', id);
  return `${siteUrl}/api/go?${params.toString()}`;
}

/**
 * Generate email subject from the notification title.
 * Sport context belongs in the title/body itself, not as a bracketed tag.
 */
export function generateEmailSubject(notification: NotificationRecord): string {
  return notification.title;
}

/**
 * Map notification type to preheader translation key
 */
function getPreheaderKey(type: string): string {
  const keyMap: Record<string, string> = {
    tournament_invitation: 'preheader.tournamentInvitation',
    match_invitation: 'preheader.matchInvitation',
    match_join_request: 'preheader.matchJoinRequest',
    match_join_accepted: 'preheader.matchJoinAccepted',
    match_join_rejected: 'preheader.matchJoinRejected',
    match_player_joined: 'preheader.matchPlayerJoined',
    match_cancelled: 'preheader.matchCancelled',
    match_updated: 'preheader.matchUpdated',
    match_starting_soon: 'preheader.matchStartingSoon',
    match_check_in_available: 'preheader.matchCheckInAvailable',
    player_kicked: 'preheader.playerKicked',
    player_left: 'preheader.playerLeft',
    account_suspended: 'preheader.accountSuspended',
    reminder: 'preheader.reminder',
    feedback_request: 'preheader.feedbackRequest',
    feedback_reminder: 'preheader.feedbackReminder',
  };
  return keyMap[type] || '';
}

const GOOGLE_PHOTOS = 'https://lh3.googleusercontent.com';

/** Only a photo stored by Rallia or a Google account photo is shown: the payload can come from a player. */
export function isProfilePhoto(url: unknown): url is string {
  if (typeof url !== 'string' || !SUPABASE_URL) return false;
  try {
    const photo = new URL(url);
    if (photo.username || photo.password) return false;
    // Account photos live under /a/ or /a-/; other paths of that host hold files anyone can upload.
    if (photo.origin === GOOGLE_PHOTOS) return /^\/a-?\/./.test(photo.pathname);
    return (
      photo.origin === new URL(SUPABASE_URL).origin &&
      /^\/storage\/v1\/(object|render\/image)\/public\//.test(photo.pathname)
    );
  } catch {
    return false;
  }
}

/** The map position as numbers, or null when it is anything else. */
export function readPosition(latitude: unknown, longitude: unknown): [number, number] | null {
  const read = (value: unknown, max: number): number | null => {
    if (typeof value !== 'number' && (typeof value !== 'string' || value.trim() === ''))
      return null;
    const n = Number(value);
    return Number.isFinite(n) && Math.abs(n) <= max ? n : null;
  };
  const lat = read(latitude, 90);
  const lng = read(longitude, 180);
  return lat && lng ? [lat, lng] : null;
}

/**
 * Generate static map image HTML
 */
function generateStaticMapHtml(latitude: number, longitude: number, locale: string): string {
  if (!GOOGLE_MAPS_API_KEY) return '';

  const mapUrl = `https://maps.googleapis.com/maps/api/staticmap?center=${latitude},${longitude}&zoom=15&size=520x200&markers=color:red|${latitude},${longitude}&key=${GOOGLE_MAPS_API_KEY}`;
  const mapsLink = `https://www.google.com/maps?q=${latitude},${longitude}`;

  return `
                <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0">
                  <tr>
                    <td style="padding: 0 0 16px 0;">
                      <a href="${mapsLink}" style="text-decoration: none;">
                        <img src="${mapUrl}" alt="${t(locale, 'match.viewOnMap')}" width="520" style="display: block; border: 0; border-radius: 8px; max-width: 100%; height: auto;" />
                      </a>
                    </td>
                  </tr>
                </table>`;
}

/**
 * Generate calendar buttons HTML (Google Calendar + .ics download)
 */
function generateCalendarButtons(
  payload: Record<string, unknown>,
  { start, end }: GameTimes,
  locale: string
): string {
  const sportName = payload.sportName as string | undefined;
  const locationName = payload.locationName as string | undefined;

  const title = sportName ? `${sportName} game on Rallia` : 'Game on Rallia';
  const location = locationName || '';

  // Google Calendar URL
  const utcStamp = (date: Date) => date.toISOString().replace(/[-:]|\.\d{3}/g, '');
  const gcalUrl = `https://www.google.com/calendar/render?action=TEMPLATE&text=${encodeURIComponent(title)}&dates=${utcStamp(start)}/${utcStamp(end)}&location=${encodeURIComponent(location)}&details=${encodeURIComponent('Created with Rallia')}`;

  // .ics download URL
  const icsUrl = `${SUPABASE_URL}/functions/v1/calendar-event?title=${encodeURIComponent(title)}&start=${encodeURIComponent(start.toISOString())}&end=${encodeURIComponent(end.toISOString())}&location=${encodeURIComponent(location)}&description=${encodeURIComponent('Created with Rallia')}`;

  return `
                <table role="presentation" cellspacing="0" cellpadding="0" border="0" width="100%">
                  <tr>
                    <td align="center" style="padding: 0 0 24px 0;">
                      <table role="presentation" cellspacing="0" cellpadding="0" border="0">
                        <tr>
                          <td style="padding: 0 8px 0 0;">
                            ${renderSecondaryButton(t(locale, 'match.addToGoogleCalendar'), gcalUrl)}
                          </td>
                          <td style="padding: 0 0 0 8px;">
                            ${renderSecondaryButton(t(locale, 'match.downloadIcs'), icsUrl)}
                          </td>
                        </tr>
                      </table>
                    </td>
                  </tr>
                </table>`;
}

/**
 * Generate status badge HTML for specific notification types
 */
function generateStatusBadge(type: string, locale: string): string {
  switch (type) {
    case 'match_cancelled':
      return renderStatusBadge(t(locale, 'match.status.cancelled'), 'red');
    case 'match_updated':
      return renderStatusBadge(t(locale, 'match.status.updated'), 'amber');
    case 'match_starting_soon':
      return renderStatusBadge(t(locale, 'match.status.startingSoon'), 'green');
    case 'match_check_in_available':
      return renderStatusBadge(t(locale, 'match.status.checkInOpen'), 'green');
    default:
      return '';
  }
}

/**
 * Generate match details card for match-related emails
 */
function generateMatchDetailsCard(
  payload: Record<string, unknown>,
  locale: string,
  siteUrl?: string
): string {
  const sportName = payload.sportName as string | undefined;
  const matchDate = payload.matchDate as string | undefined;
  const startTime = payload.startTime as string | undefined;
  const locationName = payload.locationName as string | undefined;
  const locationAddress = payload.locationAddress as string | undefined;
  const playerName = payload.playerName as string | undefined;
  const playerAvatarUrl = isProfilePhoto(payload.playerAvatarUrl) ? payload.playerAvatarUrl : null;
  const position = readPosition(payload.latitude, payload.longitude);

  if (!matchDate && !locationName && !playerName) {
    return '';
  }

  const rows: Array<{ label: string; value: string }> = [];

  if (sportName) {
    const normalized = sportName.toLowerCase().trim();
    const iconHtml =
      siteUrl && SPORT_ICONS.has(normalized)
        ? `<img src="${siteUrl}/icons/${normalized}.svg" alt="" width="20" height="20" style="vertical-align: middle; margin-right: 4px;" />`
        : '';
    rows.push({ label: t(locale, 'match.sport'), value: `${iconHtml}${escapeHtml(sportName)}` });
  }

  if (matchDate) {
    const dateLabel = startTime
      ? `${matchDate} ${t(locale, 'match.dateAt')} ${startTime}`
      : matchDate;
    rows.push({ label: t(locale, 'match.when'), value: escapeHtml(dateLabel) });
  }

  if (locationName) {
    rows.push({ label: t(locale, 'match.where'), value: escapeHtml(locationName) });
  }

  if (locationAddress) {
    rows.push({ label: t(locale, 'match.address'), value: escapeHtml(locationAddress) });
  }

  if (playerName) {
    // Show avatar next to player name if available
    const avatarHtml = playerAvatarUrl
      ? `<img src="${escapeHtml(playerAvatarUrl)}" alt="" width="32" height="32" style="display: inline-block; vertical-align: middle; border-radius: 50%; margin-right: 8px; border: 0;" />`
      : '';
    rows.push({
      label: t(locale, 'match.with'),
      value: `${avatarHtml}${escapeHtml(playerName)}`,
    });
  }

  let html = renderDetailCard(rows);

  // Add static map if coordinates are available
  if (position) {
    html += generateStaticMapHtml(...position, locale);
  }

  return html;
}

/**
 * Where each notification type lands in the app.
 *
 * `to` is an /api/go target (see apps/web/app/api/go/route.ts, which owns the
 * target -> screen-path map). `idFrom` names the payload key holding the entity
 * id; a type that needs an id but has none falls back to the app home rather
 * than emitting a link to nowhere.
 *
 * Every destination here routes through the bouncer: none of these paths exist
 * as web pages, so a universal link would 404 for anyone whose mail client
 * doesn't hand the URL to the app.
 */
interface CtaSpec {
  buttonKey: string;
  to: string;
  idFrom?: string;
}

const CTA_BY_TYPE: Record<string, CtaSpec> = {
  // Tournaments and leagues: every type opens the event itself.
  tournament_invitation: {
    buttonKey: 'match.button.viewTournamentInvitation',
    to: 'tournament',
    idFrom: 'tournamentId',
  },
  tournament_registration_open: {
    buttonKey: 'match.button.registerNow',
    to: 'tournament',
    idFrom: 'tournamentId',
  },
  tournament_registration_closing_soon: {
    buttonKey: 'match.button.registerNow',
    to: 'tournament',
    idFrom: 'tournamentId',
  },
  tournament_registration_approved: {
    buttonKey: 'match.button.viewTournament',
    to: 'tournament',
    idFrom: 'tournamentId',
  },
  tournament_registration_removed: {
    buttonKey: 'match.button.viewTournament',
    to: 'tournament',
    idFrom: 'tournamentId',
  },
  tournament_bracket_published: {
    buttonKey: 'match.button.viewDraw',
    to: 'tournament',
    idFrom: 'tournamentId',
  },
  tournament_match_ready: {
    buttonKey: 'match.button.viewDraw',
    to: 'tournament',
    idFrom: 'tournamentId',
  },
  tournament_match_completed: {
    buttonKey: 'match.button.viewDraw',
    to: 'tournament',
    idFrom: 'tournamentId',
  },
  tournament_match_walkover: {
    buttonKey: 'match.button.viewDraw',
    to: 'tournament',
    idFrom: 'tournamentId',
  },
  tournament_dispute_escalated: {
    buttonKey: 'match.button.viewDraw',
    to: 'tournament',
    idFrom: 'tournamentId',
  },
  tournament_completed: {
    buttonKey: 'match.button.viewResults',
    to: 'tournament',
    idFrom: 'tournamentId',
  },
  tournament_updated: {
    buttonKey: 'match.button.viewTournament',
    to: 'tournament',
    idFrom: 'tournamentId',
  },
  tournament_cancelled: {
    buttonKey: 'match.button.viewTournament',
    to: 'tournament',
    idFrom: 'tournamentId',
  },
  tournament_action_required: {
    buttonKey: 'match.button.viewTournament',
    to: 'tournament',
    idFrom: 'tournamentId',
  },
  payouts_setup_required: {
    buttonKey: 'match.button.viewTournament',
    to: 'tournament',
    idFrom: 'tournamentId',
  },
  tournament_partner_registered: {
    buttonKey: 'match.button.viewTournament',
    to: 'tournament',
    idFrom: 'tournamentId',
  },

  // Games.
  match_invitation: { buttonKey: 'match.button.viewInvitation', to: 'match', idFrom: 'matchId' },
  match_join_request: {
    buttonKey: 'match.button.reviewRequest',
    to: 'matchRequests',
    idFrom: 'matchId',
  },
  match_join_accepted: { buttonKey: 'match.button.viewGame', to: 'match', idFrom: 'matchId' },
  match_player_joined: { buttonKey: 'match.button.viewGame', to: 'match', idFrom: 'matchId' },
  match_updated: { buttonKey: 'match.button.viewGame', to: 'match', idFrom: 'matchId' },
  match_starting_soon: { buttonKey: 'match.button.viewGame', to: 'match', idFrom: 'matchId' },
  // Check-in is a location-gated action, so land on the game and let the
  // player press the button themselves; the label says what to do.
  match_check_in_available: { buttonKey: 'match.button.checkIn', to: 'match', idFrom: 'matchId' },
  match_new_available: { buttonKey: 'match.button.viewGame', to: 'match', idFrom: 'matchId' },
  match_spot_opened: { buttonKey: 'match.button.viewGame', to: 'match', idFrom: 'matchId' },
  nearby_match_available: { buttonKey: 'match.button.viewGame', to: 'match', idFrom: 'matchId' },
  player_left: { buttonKey: 'match.button.viewGame', to: 'match', idFrom: 'matchId' },
  reminder: { buttonKey: 'match.button.viewGameDetails', to: 'match', idFrom: 'matchId' },
  court_booking_nudge: { buttonKey: 'match.button.bookCourt', to: 'match', idFrom: 'matchId' },
  recurring_court_opened: { buttonKey: 'match.button.bookCourt', to: 'match', idFrom: 'matchId' },
  match_time_suggested: { buttonKey: 'match.button.reviewTime', to: 'match', idFrom: 'matchId' },
  match_time_suggestion_accepted: {
    buttonKey: 'match.button.viewGame',
    to: 'match',
    idFrom: 'matchId',
  },
  match_time_suggestion_declined: {
    buttonKey: 'match.button.viewGame',
    to: 'match',
    idFrom: 'matchId',
  },

  // Scores: straight into the score/feedback wizard, not the game screen.
  feedback_request: { buttonKey: 'match.button.rateGame', to: 'matchFeedback', idFrom: 'matchId' },
  feedback_reminder: { buttonKey: 'match.button.rateGame', to: 'matchFeedback', idFrom: 'matchId' },
  score_confirmation: { buttonKey: 'match.button.reviewScore', to: 'match', idFrom: 'matchId' },

  // Dead ends for this game: send the player to the games feed instead.
  match_join_rejected: { buttonKey: 'match.button.browseGames', to: 'games' },
  match_cancelled: { buttonKey: 'match.button.browseGames', to: 'games' },
  player_kicked: { buttonKey: 'match.button.browseGames', to: 'games' },
  match_unfilled_recovery: { buttonKey: 'match.button.browseGames', to: 'games' },

  // Chat.
  new_message: { buttonKey: 'match.button.viewMessage', to: 'chat', idFrom: 'conversationId' },
  chat: { buttonKey: 'match.button.viewMessage', to: 'chat', idFrom: 'conversationId' },

  // Communities.
  community_join_request: {
    buttonKey: 'match.button.reviewRequest',
    to: 'community',
    idFrom: 'communityId',
  },
  community_join_accepted: {
    buttonKey: 'match.button.viewCommunity',
    to: 'community',
    idFrom: 'communityId',
  },

  // Profile and ratings.
  rating_verified: { buttonKey: 'match.button.viewRating', to: 'profile' },
  reference_request_received: { buttonKey: 'match.button.viewRequest', to: 'referenceRequests' },
  reference_request_accepted: { buttonKey: 'match.button.viewRating', to: 'profile' },
  reference_request_declined: { buttonKey: 'match.button.viewRating', to: 'profile' },
  reference_request_dismissed: { buttonKey: 'match.button.viewRating', to: 'profile' },
  availability_refresh_reminder: {
    buttonKey: 'match.button.updateAvailability',
    to: 'availability',
  },
};

/**
 * Generate action button based on notification type
 */
function generateActionButton(
  type: string,
  payload: Record<string, unknown>,
  locale: string,
  siteUrl?: string
): string {
  const spec = CTA_BY_TYPE[type];

  if (!spec) {
    return renderCtaButton(
      t(locale, 'match.button.openRallia'),
      toGoLink('home', undefined, siteUrl, locale, `${type}_email`)
    );
  }

  const rawId = spec.idFrom ? payload[spec.idFrom] : undefined;
  const id = typeof rawId === 'string' && rawId ? rawId : undefined;

  // An id-bearing destination with no id would open a broken screen; the app
  // home is a worse landing but an honest one.
  const target = spec.idFrom && !id ? 'home' : spec.to;
  const buttonKey = spec.idFrom && !id ? 'match.button.openRallia' : spec.buttonKey;

  return renderCtaButton(
    t(locale, buttonKey),
    toGoLink(target, id, siteUrl, locale, `${type}_email`)
  );
}

/**
 * Generate HTML email content from notification
 */
export function generateEmailHtml(
  notification: NotificationRecord,
  locale: string,
  siteUrl?: string,
  unsubscribeUrl?: string,
  gameTimes?: GameTimes | null
): string {
  const { title, body, type, payload } = notification;
  const T = EMAIL_TOKENS;

  // They can no longer open the app: no buttons, no preferences link, no unsubscribe.
  const isAccountNotice = type === 'account_suspended';
  const isMatchRelated =
    type.startsWith('match_') || type === 'feedback_request' || type === 'reminder';
  const matchDetailsCard = isMatchRelated ? generateMatchDetailsCard(payload, locale, siteUrl) : '';

  const bodyHtml = body
    ? `
                <p style="margin: 0; padding: 0 0 24px 0; font-size: 16px; line-height: 1.6; color: ${T.neutral900};">
                  ${escapeHtml(body)}
                </p>`
    : '';

  // Status badge for specific notification types
  const statusBadge = generateStatusBadge(type, locale);
  const titleWithBadge = statusBadge ? `${escapeHtml(title)} ${statusBadge}` : escapeHtml(title);

  // Without the game's real hours, no button is better than a wrong one.
  const calendarHtml =
    gameTimes && CALENDAR_TYPES.has(type)
      ? generateCalendarButtons(payload, gameTimes, locale)
      : '';

  const content = `
                <h2 style="margin: 0; padding: 0 0 16px 0; font-family: Poppins, Arial, Helvetica, sans-serif; font-size: 24px; font-weight: bold; color: ${T.primary600}; letter-spacing: -0.025em; line-height: 1.2;">
                  ${titleWithBadge}
                </h2>
                ${bodyHtml}

                ${matchDetailsCard}

                ${isAccountNotice ? '' : generateActionButton(type, payload, locale, siteUrl)}

                ${calendarHtml}

                ${isAccountNotice ? '' : renderDividerAndDisclaimer(t(locale, 'match.disclaimer'))}`;

  const manageHref = toGoLink(
    'notificationPreferences',
    undefined,
    siteUrl,
    locale,
    'manage_prefs'
  );
  const manageLink = `<a href="${manageHref}" style="color: ${T.primary600}; text-decoration: none;">${t(locale, 'match.managePreferences')}</a>`;
  const footerNote = isAccountNotice
    ? t(locale, 'account.footerNote')
    : `${t(locale, 'match.footerNote')}<br>${manageLink}`;

  // Build preheader text
  const preheaderKey = getPreheaderKey(type);
  const preheader = preheaderKey
    ? t(locale, preheaderKey, payload as Record<string, string>)
    : undefined;

  return wrapInLayout({
    title: escapeHtml(title),
    content,
    footerNote,
    locale,
    preheader,
    showUnsubscribe: !isAccountNotice,
    ...(siteUrl && { siteUrl }),
    ...(unsubscribeUrl && {
      unsubscribeUrl,
      unsubscribeLabel:
        locale === 'fr-CA' || locale === 'fr'
          ? 'Se désabonner de ces courriels'
          : 'Unsubscribe from these emails',
    }),
  });
}

/**
 * Mirrors `formatIntuitiveDateInTimezone` from
 * packages/shared-utils/src/formatters/dateFormatter.ts so notifications use the
 * same Today / Tomorrow / Weekday / Date cascade as the in-app match cards.
 *
 * - Today / Tomorrow → translated label (Today, Aujourd'hui, …).
 * - Within 6 days → weekday name (Wednesday, Mercredi).
 * - Further out → "Mon, Apr 28" / "lun. 28 avr." style.
 */
function formatNearbyDate(
  matchDate: string | undefined,
  timezone: string,
  locale: string
): { text: string; relative: boolean } {
  if (!matchDate) return { text: '', relative: false };
  const parts = matchDate.split('-').map(Number);
  if (parts.length !== 3 || parts.some(n => Number.isNaN(n))) return { text: '', relative: false };

  const tz = timezone || 'America/Toronto';
  const ymd = (d: Date) =>
    new Intl.DateTimeFormat('en-CA', {
      timeZone: tz,
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
    }).format(d);

  const now = new Date();
  const today = ymd(now);
  const tomorrowDate = new Date();
  tomorrowDate.setDate(tomorrowDate.getDate() + 1);
  const tomorrow = ymd(tomorrowDate);

  if (matchDate === today) {
    return { text: t(locale, 'notification.nearby.today'), relative: true };
  }
  if (matchDate === tomorrow) {
    return { text: t(locale, 'notification.nearby.tomorrow'), relative: true };
  }

  // Compute day delta from midnight in the target timezone (matches util logic)
  const todayMidnight = new Date(`${today}T00:00:00`);
  const targetMidnight = new Date(`${matchDate}T00:00:00`);
  const daysDiff = Math.round(
    (targetMidnight.getTime() - todayMidnight.getTime()) / (1000 * 60 * 60 * 24)
  );

  const capitalize = (s: string) => (s ? s.charAt(0).toUpperCase() + s.slice(1) : s);
  // Anchor at 12:00 UTC like the shared util, so the date doesn't slip across timezones
  const [y, m, d] = parts;
  const anchored = new Date(Date.UTC(y, m - 1, d, 12, 0, 0));

  if (daysDiff >= 2 && daysDiff <= 6) {
    const weekday = new Intl.DateTimeFormat(locale, {
      timeZone: tz,
      weekday: 'long',
    }).format(anchored);
    return { text: capitalize(weekday), relative: false };
  }

  return {
    text: capitalize(
      new Intl.DateTimeFormat(locale, {
        timeZone: tz,
        weekday: 'short',
        month: 'short',
        day: 'numeric',
      }).format(anchored)
    ),
    relative: false,
  };
}

/**
 * Format a HH:MM time for the nearby_match push body.
 * EN: "6:30 PM". FR: "18 h 30" (matches shared formatTimeInTimezone's fr-CA output).
 */
function formatNearbyTime(startTime: string | undefined, locale: string): string {
  if (!startTime) return '';
  const [hStr, mStr] = startTime.split(':');
  const h = Number(hStr);
  const m = Number(mStr);
  if (Number.isNaN(h) || Number.isNaN(m)) return '';
  if (locale.startsWith('fr')) {
    return `${h} h ${String(m).padStart(2, '0')}`;
  }
  const period = h >= 12 ? 'PM' : 'AM';
  const h12 = h % 12 === 0 ? 12 : h % 12;
  return `${h12}:${String(m).padStart(2, '0')} ${period}`;
}

/**
 * Render the localized {title, body} for a `nearby_match_available` push.
 *
 * The trigger writes a compact English fallback into notification.title/body,
 * but the lock-screen experience should be in the recipient's preferred locale.
 *
 * Title leads with the host's first name when known ("Alex wants to play near
 * you"), falling back to a generic label. Body is a short invitation (when ·
 * where · join CTA); each segment drops out when its data is missing so nothing
 * leaks empty placeholders. For multi-sport recipients (payload.showSport) the
 * body leads with the capitalized sport ("Tennis tomorrow at ...") — single-sport
 * players already know the sport, so it's omitted for them.
 */
export function renderNearbyMatchPush(
  payload: Record<string, unknown> | null | undefined,
  locale: string
): { title: string; body: string } {
  const sportNameRaw = (payload?.sportName as string | undefined)?.trim();
  const sportName = sportNameRaw ? sportNameRaw.toLowerCase() : '';
  const showSport = payload?.showSport === true && sportName !== '';

  const hostName = (payload?.hostName as string | undefined)?.trim();
  const timezone = (payload?.timezone as string | undefined) ?? 'America/Toronto';

  const title = hostName
    ? t(locale, 'notification.nearby.title.host', { hostName })
    : t(locale, 'notification.nearby.title.generic');

  const date = formatNearbyDate(payload?.matchDate as string | undefined, timezone, locale);
  const timeFormatted = formatNearbyTime(payload?.startTime as string | undefined, locale);
  const timeLabel = timeFormatted
    ? t(locale, 'notification.nearby.timeAt', { time: timeFormatted })
    : '';
  const locationNameRaw = (payload?.locationName as string | undefined)?.trim();
  const locationLabel = locationNameRaw
    ? t(locale, 'notification.nearby.locationAt', { location: locationNameRaw })
    : '';
  let whenWhere = `${date.text}${timeLabel}${locationLabel}`.replace(/^[\s,]+/, '').trim();

  // Lead with the sport for multi-sport recipients. French date words are
  // lowercase mid-sentence, and so are EN today/tomorrow; EN weekdays/dates keep
  // their capital. Lowercase the lead-in accordingly so "Tennis Tomorrow" reads
  // as "Tennis tomorrow".
  if (showSport) {
    const sportLead = sportName.charAt(0).toUpperCase() + sportName.slice(1);
    if (whenWhere) {
      const lowerFirst = locale.startsWith('fr') || date.relative;
      const tail = lowerFirst ? whenWhere.charAt(0).toLowerCase() + whenWhere.slice(1) : whenWhere;
      whenWhere = `${sportLead} ${tail}`;
    } else {
      whenWhere = sportLead;
    }
  }

  const spotsRaw = payload?.spotsLeft;
  const spotsCount = typeof spotsRaw === 'number' ? spotsRaw : Number(spotsRaw);
  const cta =
    Number.isFinite(spotsCount) && spotsCount > 0
      ? t(
          locale,
          spotsCount === 1 ? 'notification.nearby.spotsCta_one' : 'notification.nearby.spotsCta',
          { count: String(spotsCount) }
        )
      : t(locale, 'notification.nearby.cta');

  const body = whenWhere ? `${whenWhere}. ${cta}` : cta;

  return { title, body };
}

/**
 * Render the localized {title, body} for a `new_message` push.
 *
 * notify_new_message hardcodes an English "Message from {sender}" title and
 * stores the raw message content as the body. For the lock screen we re-render
 * in the recipient's locale:
 *  - the title prefix is always ours, so it's localized for every chat push;
 *  - court_booking_prompt / court_booked are fully app-generated, so title AND
 *    body are localized (mirrors the in-app CourtSystemMessageCard copy);
 *  - match_organizer's body is app copy stored in the poster's locale, so it's
 *    re-rendered for the recipient;
 *  - a plain human message keeps the sender's own words as the body.
 *
 * `fallback` is the stored English title/body, used when the payload lacks the
 * fields needed to localize (older rows, missing sender name).
 */
export function renderChatMessagePush(
  payload: Record<string, unknown> | null | undefined,
  locale: string,
  fallback: { title: string; body: string }
): { title: string; body: string } {
  const messageType = payload?.messageType;
  const facility = (payload?.facilityName as string | undefined)?.trim();

  // Court system messages: fully app-generated — localize title + body.
  if (messageType === 'court_booking_prompt') {
    return {
      title: t(locale, 'notification.courtPrompt.title'),
      body: facility
        ? t(locale, 'notification.courtPrompt.body', { facility })
        : t(locale, 'notification.courtPrompt.bodyNoFacility'),
    };
  }
  if (messageType === 'court_booked') {
    const court =
      (payload?.courtLabel as string | undefined)?.trim() ||
      t(locale, 'notification.courtFallback');
    return {
      title: t(locale, 'notification.courtBooked.title', { court }),
      body: facility
        ? t(locale, 'notification.courtBooked.body', { facility })
        : t(locale, 'notification.courtBooked.bodyNoFacility'),
    };
  }

  // Human + match_organizer messages share the generic "message from {sender}"
  // title — localize it (the trigger hardcodes English).
  const senderName = (payload?.senderName as string | undefined)?.trim();
  const title = senderName
    ? t(locale, 'notification.chat.titleFrom', { senderName })
    : fallback.title;

  // match_organizer body is app copy in the poster's locale — re-render it.
  if (messageType === 'match_organizer') {
    return { title, body: t(locale, 'notification.matchOrganizer.body') };
  }

  // Plain human message: keep the sender's own words.
  return { title, body: fallback.body };
}
