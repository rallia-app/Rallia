/**
 * Texts that state a fact about the app. The matching server behaviour is
 * checked in supabase/tests/app_text_facts_test.sql.
 */
import en from '../../../shared-translations/src/locales/en-US.json';
import fr from '../../../shared-translations/src/locales/fr-CA.json';

type Tree = { [key: string]: string | Tree };

function read(tree: unknown, path: string): string | undefined {
  const value = path
    .split('.')
    .reduce<
      string | Tree | undefined
    >((node, key) => (typeof node === 'object' ? node[key] : undefined), tree as Tree);
  return typeof value === 'string' ? value : undefined;
}

const LOCALES = [
  ['en-US', en],
  ['fr-CA', fr],
] as const;

describe.each(LOCALES)('app texts in %s', (_name, locale) => {
  it('gives the real check-in distance', () => {
    const text = read(locale, 'matchDetail.checkInTooFar') ?? '';
    expect(text.match(/\d+/g)).toEqual(['500']);
  });

  it('never promises an organizer when a friendly score is contested', () => {
    for (const key of ['contestFriendlyScoreBody', 'contestFriendlyScoreDone']) {
      const text = read(locale, `matchDetail.${key}`);
      expect(text).toBeTruthy();
      expect(text).not.toMatch(/organizer decides|organizer will|organisateur (va|qui) tranche/i);
    }
  });

  it('does not offer a late entry the server refuses', () => {
    expect(
      read(locale, 'tournamentDetail.dashboard.registerCta.inviteLateDescription')
    ).toBeUndefined();
  });

  it('names every report reason', () => {
    for (const reason of ['inappropriate_behavior', 'harassment', 'spam', 'cheating', 'other']) {
      expect(read(locale, `chat.report.reasons.${reason}`)).toBeTruthy();
    }
  });

  it('has the session-ended message', () => {
    expect(read(locale, 'auth.sessionExpired')).toBeTruthy();
  });
});

it('speaks to French players with "tu" in the texts changed here', () => {
  const keys = [
    'matchDetail.checkInTooFar',
    'matchDetail.contestFriendlyScoreBody',
    'matchDetail.contestFriendlyScoreDone',
    'auth.sessionExpired',
  ];
  for (const key of keys) {
    expect(read(fr, key)).toBeTruthy();
    expect(read(fr, key)).not.toMatch(/\bvous\b|\bvotre\b|\bmatchs?\b|—/i);
  }
});
