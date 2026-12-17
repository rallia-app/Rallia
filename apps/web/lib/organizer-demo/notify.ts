import type { Format, OrganizerType, PaidEvents, PlayerCount, Sport } from './options';

const DEFAULT_FROM = 'Rallia <no-reply@updates.rallia.ca>';
const DEFAULT_TO = 'contact@rallia.ca';

const TYPE_LABELS: Record<OrganizerType, string> = {
  volunteer: 'Bénévole',
  club: 'Club ou association',
  business: 'Entreprise',
  coach: 'Entraîneur ou académie',
  other: 'Autre',
};
const FORMAT_LABELS: Record<Format, string> = { league: 'Ligues', tournament: 'Tournois' };
const SPORT_LABELS: Record<Sport, string> = {
  tennis: 'Tennis',
  pickleball: 'Pickleball',
  other: 'Autre',
};
const PLAYER_COUNT_LABELS: Record<PlayerCount, string> = {
  under_16: 'Moins de 16',
  '16_32': '16 à 32',
  '33_64': '33 à 64',
  over_64: 'Plus de 64',
};
const PAID_LABELS: Record<PaidEvents, string> = {
  free: 'Gratuits',
  paid: 'Payants',
  both: 'Les deux',
  unsure: 'Ne sait pas encore',
};

export interface DemoRequestSummary {
  id: string;
  fullName: string;
  email: string;
  phone: string | null;
  organization: string | null;
  city: string | null;
  organizerType: OrganizerType;
  formats: Format[];
  sports: Sport[];
  playerCount?: PlayerCount;
  paidEvents?: PaidEvents;
  currentTools: string | null;
  message: string | null;
  locale: string;
  source?: string;
  utmCampaign?: string;
}

function escapeHtml(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function rows(r: DemoRequestSummary): [string, string][] {
  const all: [string, string | null | undefined][] = [
    ['Nom', r.fullName],
    ['Courriel', r.email],
    ['Téléphone', r.phone],
    ['Organisation', r.organization],
    ['Ville', r.city],
    ['Organise en tant que', TYPE_LABELS[r.organizerType]],
    ['Formats', r.formats.map(f => FORMAT_LABELS[f]).join(', ')],
    ['Sports', r.sports.map(s => SPORT_LABELS[s]).join(', ')],
    ['Joueurs par événement', r.playerCount && PLAYER_COUNT_LABELS[r.playerCount]],
    ['Événements', r.paidEvents && PAID_LABELS[r.paidEvents]],
    ['Outils actuels', r.currentTools],
    ['Message', r.message],
    ['Langue', r.locale],
    ['Source', [r.source, r.utmCampaign].filter(Boolean).join(' / ')],
  ];
  return all.filter((row): row is [string, string] => Boolean(row[1]));
}

/** Emails the team about a new demo request; the reply-to is the organizer. */
export async function notifyDemoRequest(request: DemoRequestSummary): Promise<void> {
  const apiKey = process.env.RESEND_API_KEY;
  if (!apiKey) {
    console.warn('[organizer-demo-request] RESEND_API_KEY missing, no notification sent');
    return;
  }

  const lines = rows(request);
  const text = [
    'Nouvelle demande de démo organisateur.',
    '',
    ...lines.map(([label, value]) => `${label} : ${value}`),
    '',
    'Réponds à ce courriel pour écrire directement à la personne.',
    `Demande ${request.id}`,
  ].join('\n');
  const html = `<p>Nouvelle demande de démo organisateur.</p><table cellpadding="6" style="border-collapse:collapse">${lines
    .map(
      ([label, value]) =>
        `<tr><td style="color:#666;vertical-align:top">${escapeHtml(label)}</td><td style="white-space:pre-wrap">${escapeHtml(value)}</td></tr>`
    )
    .join(
      ''
    )}</table><p>Réponds à ce courriel pour écrire directement à la personne.</p><p style="color:#999;font-size:12px">Demande ${escapeHtml(request.id)}</p>`;

  const res = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: { Authorization: `Bearer ${apiKey}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({
      from: process.env.ORGANIZER_DEMO_FROM_EMAIL || DEFAULT_FROM,
      to: (process.env.ORGANIZER_DEMO_NOTIFY_TO || DEFAULT_TO).split(',').map(s => s.trim()),
      reply_to: request.email,
      subject: `Demande de démo : ${request.fullName}${request.organization ? ` (${request.organization})` : ''}`,
      text,
      html,
    }),
  });
  if (!res.ok) {
    console.error('[organizer-demo-request] notification failed:', res.status, await res.text());
  }
}
