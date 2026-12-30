import type { DigestMatch, DigestSection, DigestSuggestion } from './template.ts';

export interface SportCandidates {
  sportId: string;
  sportName: string;
  games: Array<{ score: number; data: DigestMatch }>;
  suggestions: Array<{ score: number; data: DigestSuggestion }>;
}

type Pick = { sportId: string; sportName: string; score: number } & (
  | { kind: 'match'; data: DigestMatch }
  | { kind: 'suggestion'; data: DigestSuggestion }
);

/**
 * Keep the `max` most relevant games across every sport, pad with player
 * suggestions only when games run short, and group the picks into per-sport
 * sections ordered by their best item.
 */
export function selectDigestSections(perSport: SportCandidates[], max: number): DigestSection[] {
  const games: Pick[] = [];
  const suggestions: Pick[] = [];
  for (const s of perSport) {
    for (const g of s.games) {
      games.push({ kind: 'match', sportId: s.sportId, sportName: s.sportName, ...g });
    }
    for (const g of s.suggestions) {
      suggestions.push({ kind: 'suggestion', sportId: s.sportId, sportName: s.sportName, ...g });
    }
  }

  const byScore = (a: Pick, b: Pick) => b.score - a.score;
  const topGames = games.sort(byScore).slice(0, max);
  const picks = [
    ...topGames,
    ...suggestions.sort(byScore).slice(0, Math.max(0, max - topGames.length)),
  ];

  const sections = new Map<string, DigestSection>();
  for (const pick of picks) {
    let section = sections.get(pick.sportId);
    if (!section) {
      section = { sportId: pick.sportId, sportName: pick.sportName, items: [] };
      sections.set(pick.sportId, section);
    }
    section.items.push(
      pick.kind === 'match'
        ? { kind: 'match', data: pick.data }
        : { kind: 'suggestion', data: pick.data }
    );
  }
  return Array.from(sections.values());
}
