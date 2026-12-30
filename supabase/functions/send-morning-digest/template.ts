import {
  wrapInLayout,
  renderCtaButton,
  renderDividerAndDisclaimer,
  escapeHtml,
  EMAIL_TOKENS,
} from '../_shared/email-layout.ts';
import { t } from '../_shared/email-translations.ts';
import { formatIntuitiveDate } from '../_shared/intuitive-date.ts';

/** Most games or suggestions one digest shows, across all sports. */
export const MAX_DIGEST_ITEMS = 3;

const DEFAULT_TIME_ZONE = 'America/Toronto';

export interface DigestMatch {
  id: string;
  match_date: string;
  start_time: string;
  end_time: string;
  sport_name: string;
  facility_name: string;
  facility_city: string;
  format: 'singles' | 'doubles';
  join_mode: 'direct' | 'request';
  player_expectation: 'casual' | 'competitive' | 'both' | null;
  is_court_free: boolean;
  estimated_cost: number | null;
  court_status: string | null;
  joined_count: number;
  total_spots: number;
  distance_km: number | null;
}

export interface DigestSuggestion {
  opponent_id: string;
  opponent_first_name: string;
  opponent_last_name: string;
  opponent_rating_label: string | null;
  opponent_badge_status: string | null;
  opponent_reputation_tier: string | null;
  sport_id: string;
  sport_name: string;
  facility_id: string;
  facility_name: string;
  facility_city: string;
  match_date: string;
  start_time: string;
  end_time: string;
}

/**
 * One item in a section: either a real match or a slot suggestion.
 */
export type DigestFeedItem =
  | { kind: 'match'; data: DigestMatch }
  | { kind: 'suggestion'; data: DigestSuggestion };

/**
 * One section per active sport. The edge function builds these via
 * `composeJustForYou` — matches first, suggestion-padded to MAX_DIGEST_ITEMS.
 */
export interface DigestSection {
  sportId: string;
  sportName: string;
  items: DigestFeedItem[];
}

export interface DigestEmailPayload {
  firstName: string | null;
  locale: string;
  /** Recipient's IANA time zone, for the Today / Tomorrow labels. */
  timeZone?: string;
  /** Unit of the recipient's market; km when they are outside every market. */
  distanceUnit?: 'km' | 'mi';
  sections: DigestSection[];
  appUrl: string;
  /** Signed one-click unsubscribe URL — also wired into the
   *  `List-Unsubscribe` header by the edge function. */
  unsubscribeUrl: string;
}

const TIER_BADGE: Record<string, { bg: string; text: string; label: string }> = {
  platinum: { bg: '#F0FDFA', text: '#134E4A', label: 'Platinum' },
  gold: { bg: '#FEF9C3', text: '#713F12', label: 'Gold' },
  silver: { bg: '#E2E8F0', text: '#334155', label: 'Silver' },
  bronze: { bg: '#FEF0DF', text: '#92400E', label: 'Bronze' },
};

function formatDuration(startTime: string, endTime: string): string {
  const [sh, sm] = startTime.split(':').map(Number);
  const [eh, em] = endTime.split(':').map(Number);
  let mins = eh * 60 + em - (sh * 60 + sm);
  if (mins <= 0) mins += 24 * 60;
  const h = Math.floor(mins / 60);
  const m = mins % 60;
  return m > 0 ? `${h}h${m.toString().padStart(2, '0')}` : `${h}h`;
}

function formatMatchDateTime(
  matchDate: string,
  startTime: string,
  endTime: string,
  locale: string,
  tz: string
): string {
  const dateLabel = formatIntuitiveDate(matchDate, tz, locale, {
    today: t(locale, 'digest.dateLabel.today'),
    tomorrow: t(locale, 'digest.dateLabel.tomorrow'),
  }).label;

  const [h, m] = startTime.split(':').map(Number);
  const timeObj = new Date();
  timeObj.setHours(h, m, 0, 0);
  const timeStr = timeObj.toLocaleTimeString(locale, {
    hour: 'numeric',
    minute: '2-digit',
    hour12: !locale.startsWith('fr'),
  });
  const duration = formatDuration(startTime, endTime);
  return `${dateLabel} · ${timeStr} · ${duration}`;
}

function renderMatchCard(
  match: DigestMatch,
  locale: string,
  appUrl: string,
  tz: string,
  unit: 'km' | 'mi'
): string {
  const T = EMAIL_TOKENS;
  const urlLocale = locale.startsWith('fr') ? 'fr-CA' : 'en-US';
  const matchUrl = `${appUrl}/${urlLocale}/match/${match.id}?src=email_digest`;
  const dateTime = formatMatchDateTime(
    match.match_date,
    match.start_time,
    match.end_time,
    locale,
    tz
  );
  const location = [match.facility_name, match.facility_city].filter(Boolean).join(', ');

  const ctaLabel =
    match.join_mode === 'request'
      ? t(locale, 'digest.askToJoinButton')
      : t(locale, 'digest.joinButton');

  const distanceStr =
    match.distance_km == null
      ? ''
      : unit === 'mi'
        ? `${(match.distance_km / 1.609344).toFixed(1)} mi`
        : `${match.distance_km.toFixed(1)} km`;

  const spotsLeft = match.total_spots - match.joined_count;
  let spotsLabel: string;
  if (spotsLeft <= 0) {
    spotsLabel = t(locale, 'digest.matchFull');
  } else if (spotsLeft === 1) {
    spotsLabel = t(locale, 'digest.spotLeft');
  } else {
    spotsLabel = t(locale, 'digest.spotsLeft', { count: String(spotsLeft) });
  }
  const spotsColor =
    spotsLeft <= 0 ? T.neutral500 : spotsLeft === 1 ? T.secondary500 : T.primary600;
  const spotsBg =
    spotsLeft <= 0 ? T.neutral200 : spotsLeft === 1 ? `${T.secondary500}18` : `${T.primary600}12`;

  const formatLabel =
    match.format === 'doubles'
      ? t(locale, 'digest.formatDoubles')
      : t(locale, 'digest.formatSingles');

  const vibeLabel =
    match.player_expectation && match.player_expectation !== 'both'
      ? t(
          locale,
          match.player_expectation === 'competitive'
            ? 'digest.vibeLabel.competitive'
            : 'digest.vibeLabel.casual'
        )
      : null;

  let costLabel: string | null = null;
  if (match.is_court_free) {
    costLabel = t(locale, 'digest.costFree');
  } else if (match.estimated_cost != null && match.estimated_cost > 0) {
    const perPlayer = (match.estimated_cost / match.total_spots).toFixed(0);
    costLabel = `$${perPlayer}/player`;
  }

  const courtBooked = match.court_status === 'reserved';

  const chipStyle = (bg: string, color: string) =>
    `display: inline-block; padding: 2px 8px; border-radius: 99px; font-size: 11px; font-weight: 600; background-color: ${bg}; color: ${color}; margin-right: 4px;`;

  const chips = [
    `<span style="${chipStyle(`${T.primary600}12`, T.primary600)}">${escapeHtml(formatLabel)}</span>`,
    `<span style="${chipStyle(spotsBg, spotsColor)}">${escapeHtml(spotsLabel)}</span>`,
    ...(vibeLabel
      ? [
          `<span style="${chipStyle(`${T.primary600}12`, T.primary600)}">${escapeHtml(vibeLabel)}</span>`,
        ]
      : []),
    ...(costLabel
      ? [
          `<span style="${chipStyle(`${T.primary600}12`, T.primary600)}">${escapeHtml(costLabel)}</span>`,
        ]
      : []),
  ].join('');

  return `
                <table role="presentation" cellspacing="0" cellpadding="0" border="0" width="100%" style="margin-bottom: 10px;">
                  <tr>
                    <td class="email-detail-card" style="background-color: ${T.primary50}; border: 1px solid ${T.primary100}; border-radius: 8px; padding: 14px 16px;">

                      <table role="presentation" cellspacing="0" cellpadding="0" border="0" width="100%" style="margin-bottom: 4px;">
                        <tr>
                          <td>
                            <span style="font-size: 11px; font-weight: 700; color: ${T.primary600}; text-transform: uppercase; letter-spacing: 0.07em;">${escapeHtml(match.sport_name)}</span>
                          </td>
                          ${distanceStr ? `<td align="right"><span style="font-size: 11px; color: ${T.neutral500};">${escapeHtml(distanceStr)}</span></td>` : ''}
                        </tr>
                      </table>

                      <p style="margin: 0 0 3px 0; font-size: 14px; font-weight: 700; color: ${T.neutral900}; line-height: 1.3;">
                        ${escapeHtml(dateTime)}
                      </p>

                      ${location ? `<p style="margin: 0 0 8px 0; font-size: 13px; color: ${T.neutral600};">&#128205; ${escapeHtml(location)}</p>` : ''}

                      <p style="margin: 0 0 10px 0; line-height: 1.8;">${chips}</p>

                      <table role="presentation" cellspacing="0" cellpadding="0" border="0" width="100%">
                        <tr>
                          <td style="vertical-align: middle;">
                            ${courtBooked ? `<span style="font-size: 11px; font-weight: 600; color: ${T.primary600};">&#10003; ${escapeHtml(t(locale, 'digest.courtBooked'))}</span>` : '&nbsp;'}
                          </td>
                          <td align="right" style="vertical-align: middle; padding-left: 12px; white-space: nowrap;">
                            <a href="${matchUrl}" style="display: inline-block; padding: 7px 14px; background-color: ${T.secondary500}; color: #ffffff; font-size: 12px; font-weight: 600; text-decoration: none; border-radius: 6px; font-family: Inter, Arial, Helvetica, sans-serif;">
                              ${escapeHtml(ctaLabel)} →
                            </a>
                          </td>
                        </tr>
                      </table>

                    </td>
                  </tr>
                </table>`;
}

function renderSuggestionCard(
  s: DigestSuggestion,
  locale: string,
  appUrl: string,
  tz: string
): string {
  const T = EMAIL_TOKENS;
  const urlLocale = locale.startsWith('fr') ? 'fr-CA' : 'en-US';
  const params = new URLSearchParams({
    opponent: s.opponent_id,
    facility: s.facility_id,
    sport: s.sport_id,
    date: s.match_date,
    start_time: s.start_time,
    end_time: s.end_time,
    src: 'email_digest',
  });
  const inviteUrl = `${appUrl}/${urlLocale}/match-invite/confirm?${params.toString()}`;

  const dateTime = formatMatchDateTime(s.match_date, s.start_time, s.end_time, locale, tz);
  const location = [s.facility_name, s.facility_city].filter(Boolean).join(', ');
  const name = `${escapeHtml(s.opponent_first_name)} ${escapeHtml(s.opponent_last_name.charAt(0))}.`;
  const ctaLabel = t(locale, 'digest.suggestionInviteButton');

  const tier = s.opponent_reputation_tier?.toLowerCase();
  const tierBadge = tier && TIER_BADGE[tier] ? TIER_BADGE[tier] : null;

  return `
                <table role="presentation" cellspacing="0" cellpadding="0" border="0" width="100%" style="margin-bottom: 10px;">
                  <tr>
                    <td class="email-detail-card" style="background-color: ${T.primary50}; border: 1px solid ${T.primary100}; border-radius: 8px; padding: 14px 16px;">

                      <table role="presentation" cellspacing="0" cellpadding="0" border="0" width="100%" style="margin-bottom: 4px;">
                        <tr>
                          <td>
                            <span style="font-size: 11px; font-weight: 700; color: ${T.primary600}; text-transform: uppercase; letter-spacing: 0.07em;">${escapeHtml(s.sport_name)}</span>
                          </td>
                        </tr>
                      </table>

                      <p style="margin: 0 0 3px 0; font-size: 14px; font-weight: 700; color: ${T.neutral900}; line-height: 1.3;">
                        ${escapeHtml(dateTime)}
                      </p>

                      ${location ? `<p style="margin: 0 0 8px 0; font-size: 13px; color: ${T.neutral600};">&#128205; ${escapeHtml(location)}</p>` : ''}

                      <table role="presentation" cellspacing="0" cellpadding="0" border="0" width="100%" style="margin-bottom: 8px;">
                        <tr>
                          <td style="vertical-align: middle;">
                            <span style="font-size: 13px; font-weight: 600; color: ${T.neutral900};">${name}</span>
                            ${s.opponent_rating_label ? `<span style="font-size: 12px; font-weight: 500; color: ${T.primary600}; margin-left: 6px;">${escapeHtml(s.opponent_rating_label)}</span>` : ''}
                          </td>
                          ${tierBadge ? `<td align="right" style="vertical-align: middle; padding-left: 8px; white-space: nowrap;"><span style="display: inline-block; padding: 2px 8px; border-radius: 99px; font-size: 11px; font-weight: 700; background-color: ${tierBadge.bg}; color: ${tierBadge.text};">${escapeHtml(tierBadge.label)}</span></td>` : ''}
                        </tr>
                      </table>

                      <table role="presentation" cellspacing="0" cellpadding="0" border="0" width="100%">
                        <tr>
                          <td style="vertical-align: middle;">&nbsp;</td>
                          <td align="right" style="vertical-align: middle; padding-left: 12px; white-space: nowrap;">
                            <a href="${inviteUrl}" style="display: inline-block; padding: 7px 14px; background-color: ${T.secondary500}; color: #ffffff; font-size: 12px; font-weight: 600; text-decoration: none; border-radius: 6px; font-family: Inter, Arial, Helvetica, sans-serif;">
                              ${escapeHtml(ctaLabel)} →
                            </a>
                          </td>
                        </tr>
                      </table>

                    </td>
                  </tr>
                </table>`;
}

function renderFeedItem(
  item: DigestFeedItem,
  locale: string,
  appUrl: string,
  tz: string,
  unit: 'km' | 'mi'
): string {
  return item.kind === 'match'
    ? renderMatchCard(item.data, locale, appUrl, tz, unit)
    : renderSuggestionCard(item.data, locale, appUrl, tz);
}

function renderSectionHeading(text: string): string {
  const T = EMAIL_TOKENS;
  return `
                <p style="margin: 0 0 12px 0; font-size: 11px; font-weight: 700; color: ${T.neutral600}; text-transform: uppercase; letter-spacing: 0.07em;">
                  ${escapeHtml(text)}
                </p>`;
}

export function renderMorningDigestEmail(payload: DigestEmailPayload): {
  subject: string;
  html: string;
} {
  const { firstName, locale, sections, appUrl, unsubscribeUrl } = payload;
  const tz = payload.timeZone ?? DEFAULT_TIME_ZONE;
  const unit = payload.distanceUnit ?? 'km';
  const T = EMAIL_TOKENS;

  const subject = t(locale, 'digest.subject');
  const preheader = t(locale, 'digest.preheader');
  const heading = firstName
    ? t(locale, 'digest.heading', { firstName: escapeHtml(firstName) })
    : t(locale, 'digest.headingDefault');

  const urlLocale = locale.startsWith('fr') ? 'fr-CA' : 'en-US';
  const browseGamesUrl = `${appUrl}/${urlLocale}/games?src=email_digest`;

  // Build per-sport sections. When there's only one section, fall back to the
  // generic feed heading (matches the prior single-stream digest layout). With
  // multiple sections, each gets a sport-specific heading so the reader can
  // scan to the sport they care about.
  let sectionsHtml = '';
  if (sections.length > 0) {
    if (sections.length === 1) {
      const s = sections[0];
      sectionsHtml +=
        renderSectionHeading(t(locale, 'digest.feedSection')) +
        s.items.map(item => renderFeedItem(item, locale, appUrl, tz, unit)).join('');
    } else {
      for (const s of sections) {
        const headingKey =
          s.sportName === 'tennis'
            ? 'digest.sportSection.tennis'
            : s.sportName === 'pickleball'
              ? 'digest.sportSection.pickleball'
              : 'digest.feedSection';
        sectionsHtml +=
          renderSectionHeading(t(locale, headingKey)) +
          s.items.map(item => renderFeedItem(item, locale, appUrl, tz, unit)).join('');
      }
    }
    sectionsHtml += renderCtaButton(t(locale, 'digest.browseAllGames'), browseGamesUrl);
  }

  const content = `
                <h2 style="margin: 0 0 8px 0; font-family: Poppins, Arial, Helvetica, sans-serif; font-size: 24px; font-weight: bold; color: ${T.primary600}; letter-spacing: -0.025em; line-height: 1.2;">
                  ${heading}
                </h2>

                <p style="margin: 0 0 28px 0; font-size: 15px; line-height: 1.6; color: ${T.neutral600};">
                  ${escapeHtml(t(locale, 'digest.intro'))}
                </p>

                ${sectionsHtml}

                ${renderDividerAndDisclaimer(t(locale, 'digest.disclaimer'))}`;

  const html = wrapInLayout({
    title: subject,
    content,
    footerNote: t(locale, 'digest.footerNote'),
    preheader,
    locale,
    showUnsubscribe: true,
    unsubscribeUrl,
  });

  return { subject, html };
}
