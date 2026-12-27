import { cache } from 'react';

import type { Match } from '@rallia/shared-types';
import { createServiceRoleClient } from '@/lib/supabase/server';

/** Shape returned by the Supabase query with selected relation columns */
export type MatchWithRelations = Match & {
  sport: Pick<{ name: string; slug: string }, 'name' | 'slug'> | null;
  facility: Pick<{ name: string; city: string }, 'name' | 'city'> | null;
  court: Pick<{ name: string }, 'name'> | null;
  min_rating_score: Pick<{ label: string }, 'label'> | null;
  participants:
    | {
        id: string;
        status: string;
        is_host: boolean;
        player_id: string;
        team_number: number | null;
        player: {
          profile: {
            display_name: string | null;
            profile_picture_url: string | null;
          } | null;
        } | null;
      }[]
    | null;
  // match_result is unique per match, so PostgREST embeds it as an object.
  result: {
    winning_team: number | null;
    team1_score: number | null;
    team2_score: number | null;
    disputed: boolean | null;
    sets: { set_number: number; team1_score: number; team2_score: number }[] | null;
  } | null;
};

/** A private game carries nothing but that fact: these pages and pictures are the same for everyone. */
export type SharedMatch = { isPrivate: false; match: MatchWithRelations } | { isPrivate: true };

// cache() dedupes the generateMetadata + page render pair into one query.
export const getSharedMatch = cache(async (id: string): Promise<SharedMatch | null> => {
  const supabase = createServiceRoleClient();
  const { data } = await supabase
    .from('match')
    .select(
      '*, sport:sport_id (name, slug), facility:facility_id (name, city), court:court_id (name), min_rating_score:min_rating_score_id (label), participants:match_participant (id, status, is_host, player_id, team_number, player:player_id (profile!player_id_fkey (display_name, profile_picture_url))), result:match_result (winning_team, team1_score, team2_score, disputed, sets:match_set (set_number, team1_score, team2_score))'
    )
    .eq('id', id)
    .eq('visibility', 'public')
    .maybeSingle();
  if (data) return { isPrivate: false, match: data as MatchWithRelations };

  const { data: hidden } = await supabase.from('match').select('id').eq('id', id).maybeSingle();
  return hidden ? { isPrivate: true } : null;
});
